# qbui gaps

What qbed needed from qbui and could not get, newest last. qbui is changed separately; when a gap is fixed there, its entry moves to "Fixed" with the qbui commit.

Each entry:

```
## <short title>

- Step: <roadmap step>
- Tried: <what qbed did, with the qbui API it used>
- Got: <what happened: error text, wrong drawing, crash>
- Expected: <what qbed needs>
- Smallest code: <a few lines that show it, or a file and line in qbed>
- Workaround in qbed: <none, or where the `shortcut:` comment is>
```

## Kit candidates

Parts written in qbed for the kit: `<file>` — what it does, its API, its tests.

None currently (`jsonrpc.c3` and `lsp_client.c3` moved into `qbui::kit` in qbui `ee74df1`).

## Open

### TextRun has no overlay/merge helper for layering highlights

- Step: 8
- Tried: Layering tree-sitter syntax colors, Find match backgrounds, whitespace tints, and LSP wavy diagnostic underlines onto a line's `List{TextRun}` for `cx.styled_text`.
- Got: `qbui_core` requires `TextRun[]` to be sorted and non-overlapping, with no helper to overlay a span onto existing runs while merging independent attributes (`color`, `background`, `underline`, `wavy`, `underline_color`).
- Expected: A `qbui::overlay_run(List{TextRun}* runs, TextRun overlay)` helper that splits intersecting runs and merges non-zero style attributes while keeping the list sorted and disjoint.
- Smallest code: `src/find_bar.c3` (`apply_bg_span_to_runs`) and `src/lsp_session.c3` (`apply_span_to_runs`).
- Workaround in qbed: `shortcut:` comments in `src/find_bar.c3` and `src/lsp_session.c3`.

### Native macOS Edit menu chords bypass focused TextFields in modals and inline bars

- Step: 8
- Tried: Adding Replace (`replace_input`) and Project Search (`search.input`) `kit::TextField`s alongside `find_input`, `goto_input`, and `palette.input` so `Cmd+A/C/V/X/Z` work naturally in every text field on macOS.
- Got: On macOS (`MenuSupport.NATIVE_KEYS`), `NSMenu` intercepts Edit menu chords before the focused `TextField` sees them, forcing `Workspace.edit` to enumerate every `TextField` handle by hand.
- Expected: A `kit::act_on_focused(cx, action)` helper (or automatic Edit-action routing to whichever `TextField`/`Editor` currently holds focus).
- Smallest code: `src/workspace.c3` (`Workspace.edit`).
- Workaround in qbed: manual focus checks in `Workspace.edit` (`src/workspace.c3`).

### Handle.spawn / Cx.spawn worker threads have no temp allocator initialized

- Step: 8
- Tried: Running workspace-wide file search (`project_search_task`) via `cx.spawn(&project_search_task, job)` using `@pool()` / `tmem` helpers (`path::tnew`, `file::load_temp`, `string::tformat`).
- Got: Runtime panic on the worker thread inside `qbui_core` `src/task.c3:223`: `Use '@pool_init()' to enable the temp allocator on a new thread. A temp allocator is only implicitly created on the main thread.`
- Expected: `qbui::task::run` wraps the task invocation in `@pool_init() { ... };` so background tasks spawned via `Handle.spawn` / `Cx.spawn` can freely use `@pool()` and `tmem` stdlib helpers without every task boilerplate-initializing one.
- Smallest code: `qbui_core` `src/task.c3:223` and `src/search_panel.c3` (`project_search_task`).
- Workaround in qbed: `shortcut:` `@pool_init()` wrapper inside `project_search_task` in `src/search_panel.c3`.

### kit::FileTree has no refresh(), configurable ignore filter, or row context menu

- Step: 9
- Tried: Refreshing the workspace file tree on disk changes without collapsing expanded folders, skipping build/node_modules directories consistently with Quick Open, and letting users right-click a file/folder row to create, rename, or delete it.
- Got: `kit::FileTree` (`qbui_kit` `src/headless/file_tree.c3`) only has `load(root)` (which clears all expanded state and scroll offset), hardcodes `.git` and `.DS_Store` in `is_ignored_entry`, and exposes no row right-click handler (`on_right_click` / `on_context_menu`).
- Expected: `FileTree.refresh()` preserving expanded folders and scroll position, an optional `ignore_of` callback (or ignored name list), and a row right-click / context-menu callback passing the clicked `FileTreeRow`.
- Smallest code: `src/fs_ops.c3` (`refresh_file_tree`, `render_files_panel_with_actions`).
- Workaround in qbed: `shortcut:` `refresh_file_tree` snapshots and re-expands directories around `ft.load`, and file actions live in a toolbar above the tree.

### kit::Editor has no whitespace/tab glyph rendering or hard-tab mode

- Step: 10
- Tried: Visualizing tab characters (`\t`), trailing spaces, and indentation guides in `kit::Editor`, and letting users configure hard-tab (`\t`) insertion vs spaces (e.g. for C3 / `c3fmt`).
- Got: `Editor.render` (`qbui_kit` `src/editor.c3:1038-1057`) only draws each line via `cx.styled_text(layout.text, runs, line)`, where `TextRun` can tint backgrounds or draw underlines on bytes but cannot draw faint `→` arrows for `\t`, `·` dots for spaces, or vertical indent guide lines. In addition, `Editor.act(TAB)` (`src/editor.c3:343-349`) always inserts `self.tab_width` spaces with no `bool insert_spaces` option to insert `\t`, and `Editor` has no built-in auto-indent on `NEWLINE` or matching-bracket highlight.
- Expected:
  1. A `show_whitespace` / `render_whitespace` mode (`NONE`, `SELECTION`, `BOUNDARY`, `ALL`) and optional indent guides on `kit::Editor` rendering faint `→` glyphs for `\t` and `·` dots for spaces.
  2. `bool insert_spaces` on `kit::Editor` so pressing `Tab` inserts `\t` when false (and auto-indent on `NEWLINE` + optional bracket-pair highlight).
- Smallest code: `src/editor_actions.c3` (`overlay_whitespace_runs`).
- Workaround in qbed: `shortcut:` `overlay_whitespace_runs` tints `\t` (with a muted background + accent underline), trailing whitespace (amber background), and spaces via `TextRun`.

### Cx lacks set_tab_stop and add_system_font wrappers for live settings reload

- Step: 10
- Tried: Updating the monospace font's visual tab stop width (`tab_width`) and reloading a newly configured `font_family` live inside `Workspace.reload_settings(Cx* cx)` when `settings.json` changes.
- Got: `App.set_tab_stop(FontId, float)` and `App.add_system_font(String)` exist on `App` (`qbui_core` `src/text.c3:137, 155`), but `Cx` exposes neither, so handlers can only apply `font_family` and `set_tab_stop` at startup in `main.c3` without touching `cx.app`.
- Expected: `Cx.set_tab_stop(FontId id, float spaces)` and `Cx.add_system_font(String name, float weight = 400)` forwarding to `self.app`.
- Smallest code: `src/main.c3` (`main`) and `src/editor_actions.c3` (`set_tab_width`).
- Workaround in qbed: `font_family` and `set_tab_stop` apply at startup; live `tab_width` updates `ed.tab_width` and indent actions.

### kit::lsp::LspClient lacks references, rename, codeAction, signatureHelp and stderr forwarding

- Step: 11
- Tried: Expanding C3 language server UX beyond diagnostics, completion, definition, and hover to include Find References, Rename Symbol, Code Actions (Quick Fix), Signature Help, and surfacing `ccu-lsp` stderr diagnostics in Output.
- Got: `kit::lsp::LspClient` (`qbui_kit` `src/lsp.c3`) only implements `INITIALIZE`, `COMPLETION`, `DEFINITION`, `HOVER`, and `SHUTDOWN`, and `stderr_drain_main` silently discards all stderr bytes from the language server process.
- Expected: Request/response support for `textDocument/references`, `textDocument/rename`, `textDocument/codeAction`, and `textDocument/signatureHelp` on `LspClient`, plus forwarding stderr lines as `LspEventKind.STDERR` (and optional `cwd:` / `env:` on `lsp::start`).
- Smallest code: `qbui_kit` `src/lsp.c3:64-81` (`RequestKind`, `LspEventKind`) and `src/lsp_session.c3`.
- Workaround in qbed: none (qbed sticks to `kit::lsp`'s implemented requests and adds `Code: Restart Language Server` for recovery).

### kit::Editor.show_hover only renders plain text (no styled runs or Markdown)

- Step: 11
- Tried: Rendering LSP `textDocument/hover` responses with C3 syntax-colored signatures and Markdown formatting.
- Got: `Editor.show_hover(String text)` (`qbui_kit` `src/editor.c3:849-864`) renders `self.hover_text` with a single plain `cx.text(...)` call, forcing qbed to strip fenced code blocks into plain text.
- Expected: Either `show_hover` accepting styled `TextRun[]` (or a hover content callback) so code signatures inside hover cards can be syntax-colored and monospaced.
- Smallest code: `qbui_kit` `src/editor.c3:849-864` (`hover_popup`) and `src/lsp_session.c3` (`format_hover_plain`).
- Workaround in qbed: `format_hover_plain` in `src/lsp_session.c3` strips fenced code delimiters to plain text.

### No streaming child-process helper in qbui

- Step: 12
- Tried: Running project build/test tasks (`c3ro test`, `c3ro build`) and `c3fmt` from qbed and streaming their stdout/stderr lines incrementally into the Output panel.
- Got: `Handle.spawn` / `Cx.spawn` only supports one-shot task return values (no incremental line/chunk callback or cancellation handle), and `std::os::process::spawn` has no `cwd` option, forcing apps to buffer full output in a `LibcAllocator` worker until the child exits.
- Expected: A `Handle.watch`-style streaming child-process helper (with `cwd:`, `env:`, incremental stdout/stderr delivery, and cancellation on entity release / `App.free`).
- Smallest code: `src/git_tasks.c3` (`spawn_workspace_task`, `run_task_worker`, `run_process_capture`).
- Workaround in qbed: `shortcut:` one-shot `cx.spawn(&run_task_worker, job)` collecting up to 512 KiB until exit in `src/git_tasks.c3`.

### kit::Dock has no right-click context menu hook on document tabs

- Step: 12
- Tried: Adding a right-click context menu on document tabs (`Close Other Tabs`, `Close All Tabs`, `Copy Relative Path`).
- Got: `kit::Dock` exposes `on_change` and `on_close` for document tabs, but no `on_context_menu` / `on_right_click` handler reporting which tab was right-clicked.
- Expected: `dock.on_context_menu(cx, cx.handler(&Workspace.tab_context_menu))` setting `dock.context_panel` (like `dock.closing` on `on_close`).
- Smallest code: `src/commands.c3` and `src/git_tasks.c3` (`close_other_tabs`, `close_all_tabs`, `copy_relative_path`).
- Workaround in qbed: tab actions are exposed in the File menu and Command Palette.

### kit::FileTree has no per-row color or badge hook for Git status

- Step: 12
- Tried: Highlighting Git modified / untracked filenames and adding status badges (`M`, `U`) inside the workspace sidebar file tree.
- Got: `kit::FileTree` (`qbui_kit` `src/headless/file_tree.c3`) only lets apps customize per-row icons via `icon_of`, with no callback for per-row text color or trailing badge text.
- Expected: A per-row decoration hook (or optional color/badge fields returned by a callback) on `kit::FileTree`.
- Smallest code: `src/git_tasks.c3` (`git_status_task`, `apply_git_status_result`).
- Workaround in qbed: qbed shows the Git branch in the status bar and per-line diff markers in `kit::Editor`'s gutter.

### kit::CommandPalette binds ctrl+p and ctrl+n, colliding with primary+p and primary+n on Linux and Windows

- Step: 12
- Tried: Switching an open `kit::CommandPalette` from Commands mode to Quick Open Files mode by pressing `primary+p` (`Quick Open File…`), which is bound in the workspace menu bar.
- Got: `CommandPalette` (`qbui_kit` `src/headless/command_palette.c3:286-287`) unconditionally binds `cx.on_key("ctrl+n", &CommandPalette.step, 1)` and `cx.on_key("ctrl+p", &CommandPalette.step, -1)`. On macOS `primary` is `cmd` so `primary+p` passes through to the menu bar, but on Linux and Windows `primary+p` is `ctrl+p` and is consumed by the focused palette as "move selection up".
- Expected: Only bind Emacs `ctrl+n`/`ctrl+p` list navigation on macOS (or make it opt-in / lower priority than menu shortcuts) so `primary+p` and `primary+n` remain usable while the palette is open on Linux and Windows.
- Smallest code: `qbui_kit` `src/headless/command_palette.c3:286-287` and `test/qbed_test.c3` (`palette_supports_mode_switching_and_select_all_inside_search_input`).
- Workaround in qbed: `shortcut:` in `test/qbed_test.c3` tests `FILES -> COMMANDS` (`primary+shift+p`) on all OSes and limits the `COMMANDS -> FILES` (`primary+p`) assertion to macOS.

### kit::Editor.highlight callback does not pass Editor* (caret / selection)

- Step: 13
- Tried: Highlighting matching brackets around the caret and other occurrences of the current selection inside `workspace_editor_highlight`.
- Got: `kit::HighlightFn` (`qbui_kit` `src/editor.c3`) receives `(void* data, Theme* theme, sz row, String line, List{TextRun}* runs)` without `Editor*`, so apps cannot read the live caret, selections, or revision during `Editor.render` without stashing a raw `kit::Editor*` pointer inside `hook_data`.
- Expected: Pass `Editor* editor` (or a read-only highlight context with `editor`, `theme`, `row`, `line`) into `HighlightFn` so caret-dependent overlays do not require storing raw entity pointers in `hook_data`.
- Smallest code: `src/editor_highlights.c3` (`overlay_bracket_runs`, `overlay_selection_occurrence_runs`) and `src/workspace.c3` (`TabSyntax.editor`).
- Workaround in qbed: `shortcut:` `TabSyntax` stores `kit::Editor* editor` (safe because `entity::Slot.value` never moves, and cleared before `editor.release(cx)`).

## Fixed

### Handle.watch lacks a Cx.watch sibling

- Step: 9
- Tried: Re-attaching the workspace folder watch inside `Workspace.open_folder(Cx* cx, String dir)` when switching folders.
- Got: `Cx` exposed `cx.unwatch`, `cx.spawn`, `cx.send_after`, and `cx.send_every`, but had no `cx.watch` method, forcing `Workspace` to call `self.handle.watch(cx, ...)`.
- Expected: `macro WatchId? Cx.watch(&self, String path, method, bool recursive = false, Duration debounce = WATCH_DEBOUNCE)` matching `Cx.unwatch`.
- Smallest code: `src/fs_ops.c3` (`sync_workspace_watch`).
- Workaround in qbed: removed (`sync_workspace_watch` now calls `cx.watch(...)` directly).
- Fixed in qbui `v0.8.1`: `Cx.watch` forwards to `entity::current(self).watch(...)`.

### No file-watching API in qbui

- Step: 7
- Tried: Watching qbed's config folder (`themes.json` and `keymap.json`) for external edits so theme and keymap changes reload automatically without polling or writing OS-specific kqueue/inotify/ReadDirectoryChangesW code in qbed.
- Got: qbui exposes no file-watching API (`Platform`, `App`, `Cx`, and `qbui::kit` have no watcher handle or file-change event yet).
- Expected: Cross-platform file/directory watching in qbui delivering debounced change notifications to entities so apps stay idle until watched files change.
- Smallest code: `src/workspace.c3` (`create_workspace`, `Workspace.settings_changed`) and `test/settings_test.c3`.
- Workaround in qbed: removed (`SETTINGS_POLL_INTERVAL`, `POLL_SETTINGS`, and `Workspace.settings_timer` deleted; `create_workspace` now watches `config_dir` via `Handle.watch` into `Workspace.settings_changed`).
- Fixed in qbui `3114af5`: `Handle.watch(ctx, path, &T.method, recursive:, debounce:)` and `unwatch` watch files and folders with FSEvents, inotify, or Windows change notifications and deliver debounced `FileChange` events.

### kit::Editor completion popup has no max height, scroll region, or detail truncation

- Step: 7
- Tried: Displaying LSP completions from `ccu-lsp` when there are many candidates or long C3 function signatures in `kit::Completion.detail`.
- Got: `completion_popup` (`qbui_kit` `src/completion.c3:153-193`) stacks all `self.matches` (up to `COMPLETION_LIMIT = 20`) vertically with no `max_h` or `Scroll`, and renders `item.detail` with `.nowrap = true` and no `.ellipsis = true` or default `max_w`. Long signatures stretch the popup wider than the editor (pinning it to the left edge), and 20 rows cover nearly half the window with no keyboard scroll-into-view.
- Expected: A bounded, scrollable completion popup (`max_h` + `Scroll` keeping `self.chosen` in view on Up/Down/PageUp/PageDown) with bounded `max_w` and `.ellipsis = true` on `item.detail` (and `item.label`) so long signatures truncate cleanly without stretching or clipping mid-glyph.
- Smallest code: `qbui_kit` `src/completion.c3`, `src/theme.c3` (`completion_look`), and `src/lsp_session.c3` (`collect_matching_completions`).
- Workaround in qbed: removed (`MAX_VISIBLE_COMPLETIONS`, `MAX_COMPLETION_DETAIL_CHARS`, and manual detail truncation deleted; `collect_matching_completions` now passes up to `kit::COMPLETION_LIMIT` items and `kit::Editor` scrolls and ellipsizes labels and details).
- Fixed in qbui `6814e9c`: `kit::Editor`'s completion popup is bounded to `COMPLETION_ROWS` (10) rows with virtual scrolling and `COMPLETION_MAX_WIDTH` (480, overridable via `completion_look.box.max_w` / `max_h`), and ellipsizes long labels and details.

### Focused element loses focus when Dock or sibling layout changes

- Step: 7
- Tried: Keeping keyboard focus on the active `kit::Editor` when toggling a dock panel (`Cmd/Ctrl+B` hiding the Files sidebar, `Cmd/Ctrl+J` opening Problems) or opening/closing an inline bar above the editor.
- Got: `Element.key()` (`qbui_core` `src/element.c3:34-49`) hashes every ancestor up to the window root even when `Style.key` is set on the element, and `App.focused_element` (`qbui_core` `src/focus.c3:62-71`) drops focus when `find_focusable(root, window.focus_key)` returns `null`. Collapsing or expanding a `kit::Dock` split changes the ancestor path of the center `Editor`, silently unfocusing the editor after toggling the sidebar.
- Expected: Either `Style.key` scoping `Element.key()` (or an entity-local focus key / fallback to `first_focusable_of(root, focus_index)` when `focus_key` no longer matches an element of the still-live focused entity) so rearranging sibling panels does not drop keyboard focus.
- Smallest code: `qbui_core` `src/focus.c3` and `src/workspace.c3`.
- Workaround in qbed: removed (`layout_focus_sig`, `workspace_layout_focus_sig`, `focus_key = 0`, and `is_text_field_focused` deleted; qbed now uses `cx.focused` and `app.focus`).
- Fixed in qbui `13c41be` and `f7c5da8`: `App.focused_element` falls back to the live focused entity's first focusable element when ancestors change, and `cx.focused` / `app.focused` / `handle.focused` / `app.focus` / `handle.focus` avoid reading window focus fields.

### Scroll bars cannot auto-hide while resting or be hidden

- Step: 7
- Tried: Hiding the horizontal scrollbar on the document tab strip (`kit::@tab_strip`) and vertical scrollbars on idle panels (`Problems`, `Output`, `Editor`) until hovered or scrolled, so narrow strips like the 26px tab bar do not permanently display a gray bar across the bottom of tabs.
- Got: `push_scroll_bars` (`qbui_core` `src/draw.c3:169-183`) treats `scroll_bar.color.a == 0` as "fall back to default `SCROLL_BAR_COLOR` (alpha 140)" instead of hidden, has no auto-hide / fade-on-idle mode, and `kit::@tab_strip` (`qbui_kit` `src/tab_strip.c3:42`) hardcodes an always-visible scrollbar color.
- Expected: An auto-hide option (or `scroll_bar.auto_hide` / `hidden`) on `ScrollBar` so scroll thumbs appear while scrolling or hovering and fade out at rest, plus honoring an explicitly transparent/hidden scrollbar on `kit::@tab_strip`.
- Smallest code: `qbui_core` `src/style.c3` (`ScrollBarMode`), `src/theme.c3`, and `src/workspace.c3` (`render_problems_panel`, `render_output_panel`).
- Workaround in qbed: removed (`problems_hovered`, `output_hovered`, `set_problems_hovered`, `set_output_hovered`, and the hover `alpha(1)` workaround deleted; scroll regions and looks now use `ScrollBarMode.AUTO_HIDE`).
- Fixed in qbui `8175884`: `ScrollBar.mode` (`ALWAYS`, `AUTO_HIDE`, `HIDDEN`) lets scroll bars auto-hide after resting or stay hidden, including on `TabStripLook.tabs` and `DockLook.document_strip`.

### kit::Dock cannot host dynamic, closable document tabs

- Step: 6
- Tried: Letting open file tabs participate in docking (dragging a file tab to split editors side-by-side or across groups, and unifying document tabs with dock groups instead of nesting `kit::@tab_strip` inside a static `"Editor"` panel).
- Got: `kit::Dock` (`qbui_kit` `src/headless/dock.c3:27-32, 102-108, 284-295`) only supported static, permanently registered panels with no `open`, `remove`, `rename`, or `close` callback, no document tab chrome or horizontal scrolling, and no separation between tool panels and document panes.
- Expected: Dynamic closable document tabs on `kit::Dock` (`open`/`remove`/`rename`, `on_dock_close`, modified/detail/icon chrome, horizontal scrolling, and dragging documents to split editor groups while keeping the center panel as the empty view).
- Smallest code: `src/dock_layout.c3` (`make_dock_base`, `load_dock_layout`) and `src/workspace.c3` (`render_document_pane`, `Workspace.dock_close_document`).
- Workaround in qbed: removed (`render_editor_pane`, `render_tab_bar`, `tab_scroll` and `tab_bar_hovered` deleted; open files now live directly in `kit::Dock` as closable document tabs).
- Fixed in qbui `1670329`: `Dock.open`, `Dock.remove`, `Dock.rename`, `DockPanel.modified`, `kit::on_dock_close`, scrolling document strips, editor-group splitting, center empty view, and `Dock.save`/`Dock.load` keeping split document groups when reopened before `load`.

### CommandPalette.open_items drops PaletteItem.icon

- Step: 6b
- Tried: Passing `kit::PaletteItem`s with `.icon = kit::file_icon(f.rel_path)` (and command icons) into `kit::CommandPalette.open_items`.
- Got: `CommandPalette.open_items` (`qbui_kit` `src/command_palette.c3:105-115`) copies `label`, `detail`, `shortcut`, `search_text`, and `disabled` into `self.items`, but omits `.icon = item.icon`, leaving every stored item with a zero `Icon` even though `render_palette_label` (`src/command_palette.c3:383`) renders `item.icon`.
- Expected: `CommandPalette.open_items` copies `.icon = item.icon` into each stored `PaletteItem`.
- Smallest code: `qbui_kit` `src/command_palette.c3:105-115` and `src/workspace.c3` (`open_file_search`, `open_command_palette`).
- Workaround in qbed: `shortcut:` comments in `src/workspace.c3` (`open_command_palette` and `open_file_search` copy `item.icon` onto `pal.items[i].icon` right after `pal.open_items`).
- Fixed in qbui: `67cc8d6` (`open_items` keeps each item's icon).

### kit::Dock panels cannot be hidden or collapsed

- Step: 6
- Tried: Keeping qbed's keyboard panel toggles (`Cmd/Ctrl+B` for the Files sidebar and `Cmd/Ctrl+J` for the bottom Problems/Output panel) hiding/collapsing a panel completely the way `kit::Split.collapsed` did.
- Got: `kit::Dock` (`qbui_kit` `src/headless/dock.c3`) had no hidden or collapsed state on panels or groups (`DockPanel` only tracked `id`, `title`, `group` and `order`), and `Dock.load` re-inserted any registered panel missing from the JSON layout into the first group.
- Expected: Hide/collapse support on `kit::Dock` panels or groups (persisted in `Dock.save` / `Dock.load`) so keyboard toggles and hide buttons can close a panel and restore it to its previous split/group.
- Smallest code: `src/dock_layout.c3` (`make_dock`, `dock_panel_showing`, `dock_toggle_panel`) and `src/workspace.c3` (`build_menu_group`).
- Workaround in qbed: removed (`dock_toggle_files`, `dock_toggle_bottom`, `dock_split_files_left`, `dock_panel_separate`, `dock_bottom_open` deleted; menus and Zed-style status bar icon buttons wire `cx.on_click(self.dock, &kit::Dock.toggle, panel)` and dock helpers use `dock.set_hidden` / `dock.showing`).
- Fixed in qbui e044083 (with sheets and resizable pinned columns in a24950b, e75e52b, e0ab656 on `feat/dock-tool-stripes`): `Dock.set_hidden`, `Dock.showing`, `Dock.toggle`, `LEFT`/`RIGHT` tool stripes, and `sheet: true` floating/pinned panels persisted in `Dock.save` / `Dock.load`.

### kit::Dock always renders a tab strip on every group (no chrome-less center panel)

- Step: 6
- Tried: Placing qbed's editor area (which already renders `kit::@tab_strip` for open files) inside `kit::Dock` alongside `Files`, `Problems` and `Output` without showing a redundant `"Editor"` dock tab bar above the document tabs.
- Got: `headless::@dock` unconditionally rendered `look.strip` with a draggable tab for every group, stacking an `"Editor"` dock tab strip directly on top of qbed's document tab strip.
- Expected: Support for a central / strip-less panel on `kit::Dock` that omits the dock tab strip when alone in its group, is not dragged away as a tool tab, and accepts edge splits without `MIDDLE` tab-merging.
- Smallest code: `src/dock_layout.c3` (`make_dock` calling `dock.add_center(PANEL_EDITOR)`).
- Workaround in qbed: removed (`DOCK_PANELS` deleted; `make_dock` registers `PANEL_EDITOR` via `dock.add_center`).
- Fixed in qbui e044083 (`feat/dock-tool-stripes`): `dock.add_center(id)` registers a center panel with no dock tab when alone, never dragged or hidden, and rejecting `MIDDLE` drops.

### kit::Dock tab styling lacks active/inactive title styles and tab chrome

- Step: 6
- Tried: Matching `kit::Dock`'s panel tab strip to `kit::@tab_strip` and qbed's Zed-like look (muted inactive tab titles, crisp bottom border under the strip, vertical tab dividers, active tab accent indicator, and panel icons).
- Got: `DockLook` had only one `Style title` shared by both shown and inactive tabs, drew no border below the strip or between tabs, and had no tab icon support.
- Expected: Separate active/inactive title styles (`title` and `shown_title`) in `DockLook`, strip bottom border / active tab indicator consistent with `kit::@tab_strip`, and per-tab icons.
- Smallest code: `qbui_kit` `src/dock.c3` (`dock_look`) and `src/workspace.c3` (`Workspace.render`).
- Workaround in qbed: removed (`shortcut:` comment in `src/workspace.c3` deleted; `kit::@dock` now draws `kit::dock_look` matching `kit::@tab_strip`).
- Fixed in qbui a7bc625 and e044083 (`feat/icon-buttons`, `feat/dock-tool-stripes`): `DockLook` now has `shown_title`, `title`, `marker`, `rule`, `divider`, and per-panel `icon`.

### App.free joins background tasks before freeing entities

- Step: 5
- Tried: Reading `Content-Length` framed LSP messages from `ccu-lsp`'s captured stdout pipe (`std::os::process`) with qbui's `Handle.spawn` (one worker task reading one frame at a time and returning it to `Workspace.update`, which handles it and spawns the next read), and shutting down `ccu-lsp` in `Workspace.free()`.
- Got: `App.free` (`qbui_core` `src/app.c3:181-182`) called `self.end_tasks()` (joining all running `Handle.spawn` threads) *before* calling `self.entities.free()` (which invokes `Workspace.free()`). When a `Handle.spawn` task was blocked in `Process.read_stdout` waiting for the next LSP message, `app.free()` deadlocked in `task.thread.join()` because the child process was never closed until `Workspace.free()` ran.
- Expected: Either a pre-shutdown hook / cancellation signal before `App.end_tasks()` joins tasks, or letting entities stop external resources (such as child processes or sockets) before waiting on their tasks to finish.
- Smallest code: `qbui_core` `src/app.c3:181-182`, `src/lsp_session.c3` (`Workspace.stop`).
- Workaround in qbed: removed (`shortcut:` calls to `stop_lsp` in `src/main.c3` and `test/lsp_workspace_test.c3` deleted, plus close-time `stop_lsp` calls in `src/workspace.c3`; `Workspace.stop` now stops `ccu-lsp`).
- Fixed in qbui d9a45c1: `App.free` calls every live entity's `fn void T.stop(&self)` via `entities.stop_all()` before `end_tasks()` joins background tasks.

### TextRun lacks underline_color and wavy underline style

- Step: 5
- Tried: Drawing red/amber diagnostic underlines under erroneous C3 tokens while keeping tree-sitter syntax foreground colors intact.
- Got: `qbui::TextRun` (`qbui_core` `src/text.c3:223-228, 484-487`) only had `bool underline`, which drew a straight line in `run.color` (the token's foreground color), with no separate `Color underline_color` and no wavy/squiggly underline style.
- Expected: An independent `Color underline_color` (defaulting to `run.color` when zero) and optional underline style (straight / wavy) on `TextRun`.
- Smallest code: `qbui_core` `src/text.c3:225-229, 485-509` and `src/lsp_session.c3` (`overlay_diagnostic_runs`, `apply_span_to_runs`).
- Workaround in qbed: removed (background tint workaround and `diagnostic_tint` deleted; `apply_span_to_runs` now sets `wavy = true` and `underline_color`).
- Fixed in qbui f45c35a: `TextRun` now has `bool wavy` and `Color underline_color` (defaulting to `run.color` / element text color when zero).

### kit::Editor has no gutter markers

- Step: 5
- Tried: Showing per-line LSP error/warning/info/hint diagnostic icons with tooltips in `kit::Editor`'s line-number gutter.
- Got: `Editor.render` (`qbui_kit` `src/editor.c3:838-846`) rendered only the right-aligned line number in a fixed `gutter`-wide box with `self.look.muted`, offering no gutter decoration callback, marker slot, or per-line click/hover hook.
- Expected: A gutter marker/decoration hook on `kit::Editor` (e.g. a per-row callback or line-marker table with severity color/icon and tooltip/click handler) drawn alongside line numbers inside the editor's own scroll list.
- Smallest code: `qbui_kit` `src/editor.c3:54, 107-109, 951-955` and `src/lsp_session.c3` (`workspace_editor_marker`).
- Workaround in qbed: removed (external `render_diagnostic_gutter` column deleted; tabs now set `editor.marker`, `editor.marker_data`, and `editor.marker_width`).
- Fixed in qbui dcdd886: `kit::Editor` now exposes `marker` (`fn void(void* data, Cx* cx, sz row)`), `marker_data`, and `marker_width`, drawing a column left of the line numbers inside each editor row.

### kit::Editor has no pointer-hover or hover popup API

- Step: 5
- Tried: Triggering LSP `textDocument/hover` when resting the pointer over a symbol and showing a hover card anchored at the symbol.
- Got: `Editor.render` (`qbui_kit` `src/editor.c3:828-830`) attached `on_pointer_move` (`Editor.drag`) directly to its `@list`, so ancestor elements never received pointer moves over the editor (`qbui_core` `src/input.c3:189`), and `Editor` exposed no pointer-hover callback or hover popup hook.
- Expected: Public `Editor` hover dwell callback with byte offset and anchored hover popup API.
- Smallest code: `qbui_kit` `src/editor.c3:765-827, 978-983` and `src/lsp_session.c3` (`Workspace.hover_asked`, `apply_hover_event`).
- Workaround in qbed: removed (`LspHover`, `caret_anchor_in_editor`, and custom `render_lsp_hover_popup` deleted).
- Fixed in qbui 8d6bede (`feat/editor-hover-and-app-completion`): `kit::on_hover_asked(cx, handle, on)` fires after the pointer rests `kit::HOVER_DELAY` on the text with `editor.hover_at` set to the byte offset, and `editor.show_hover(text)` displays the hover popup at `hover_at`.

### kit::Editor completion has no external provider API

- Step: 5
- Tried: Populating `kit::Editor`'s completion popup from async LSP `textDocument/completion` responses (with label, detail signature, and replacement text) triggered by `Ctrl+Space` or `.` / `:`.
- Got: `Editor.matches` (`qbui_kit` `src/editor.c3:98-103` and `src/completion.c3:16-71`) was a `List{String}` populated solely by synchronous local word scanning in `Editor.complete()`, with no async provider hook, structured completion item type, or public API to supply completion items.
- Expected: A structured completion item API on `kit::Editor` (supporting external/async providers, trigger characters, item metadata, and range replacement) so the editor handles keyboard navigation and popup anchoring natively.
- Smallest code: `qbui_kit` `src/editor.c3:103-110, 287-289`, `src/completion.c3:10-14, 65-111`, and `src/lsp_session.c3` (`Workspace.completion_asked`, `apply_completion_event`).
- Workaround in qbed: removed (keymap stripping, `LspCompletion`, and custom `render_lsp_completion_popup` deleted).
- Fixed in qbui 6922324 (`feat/editor-hover-and-app-completion`): `editor.app_completes = true`, `editor.complete_after = ".:"`, `kit::on_completion_asked(cx, handle, on)`, and `editor.show_completions(kit::Completion[] { label, detail, insert }, from)` let the app supply async completions while `Editor` keeps keys, popup, and accept.

### Editor.highlight lacks user context, line index and theme

- Step: 4
- Tried: Wiring per-tab tree-sitter syntax highlighting (multi-line block and doc comments, Markdown inline and code-fence injections, scrolled viewports, light/dark theme switching, and IME composition) into `kit::Editor.highlight` across multiple open tabs.
- Got: `kit::Highlighter` (`qbui_kit` `src/editor.c3:46`) is `fn void(String line, List{TextRun}* runs)` and `Editor.render` (`qbui_kit` `src/editor.c3:862-866`) calls `self.highlight(layout.text, &runs)` inside `cx.@list` with only the single line string (already spliced with active IME composition text) and no user-data pointer, no 0-based line index (`row`) or buffer byte offset, and no `Theme*`. A highlighter callback therefore cannot tell which `Editor`/tab is rendering when multiple tabs render in one frame (e.g. on a theme switch), cannot map a scrolled visible line back to its position in a full-document syntax tree (especially when identical lines appear both inside and outside multi-line block comments), cannot adapt syntax colors directly to light/dark themes, and cannot distinguish spliced IME composition bytes from document bytes.
- Expected: A stateful, context-aware highlighter hook on `kit::Editor` (for example `fn void(void* data, Editor* editor, sz row, String line, Theme* theme, List{TextRun}* runs)` with a `void* highlight_data` field or an interface), or pre-composition highlighting where `Editor` shifts runs around the active composition.
- Smallest code: `qbui_kit` `src/editor.c3:46, 862-866` (`alias Highlighter` and `self.highlight(layout.text, &runs)`), `src/workspace.c3` (`create_workspace`, `HighlightRenderPass`, `begin_highlight_pass`, `workspace_editor_look`, `workspace_editor_highlight`).
- Workaround in qbed: removed; `src/workspace.c3` now uses `editor.highlight_data` with the new `kit::Highlighter` signature and feeds `ts_tree_edit` from `editor.buffer.on_change` / `change_data`.
- Fixed in qbui e12be01 (`feat/highlighter-document-state`): `kit::Highlighter` is now `fn void(void* data, Theme* theme, sz row, String line, List{TextRun}* runs)` with `editor.highlight_data` (passing `line` without IME composition and shifting runs around it), and `editor.buffer.on_change` / `change_data` (`rope::ChangeFn`) reports every edit, undo, redo and `set_text` with start/old_end/new_end bytes, lines and columns for `ts_tree_edit`.

### Menu bar intercepts chords before focused elements and swallows disabled items

- Step: 3
- Tried: Pressing standard editing shortcuts (`primary+a`, `primary+c`, `primary+x`, `primary+v`, `primary+z`) inside a focused `kit::TextField` inside the modal `CommandPalette` while the application menu bar defines `Edit -> Select All`, `Copy`, `Cut`, `Paste`, `Undo`, `Redo` with those chords.
- Got: `App.key` (`qbui_core` `src/input.c3:534`) runs `menu_key` before element key handlers (contrary to `docs/reference/elements.md:153`, which says the App runs a menu item when no element took the key), and `menu_key` (`qbui_core` `src/menu.c3:136-147`) returns `true` for every matching chord even when `item.disabled` is `true`. As a result, disabling `Edit` menu items while a modal is open swallows `primary+a/c/x/v/z` before `TextField` can handle them, and leaving them enabled dispatches them to the menu handler (targeting the background `Editor`) instead of the focused `TextField`.
- Expected: Key events should be offered to the focused element (especially inside a `PopupSide.COVER` modal) before falling through to `menu_key`, or disabled menu items should not consume the key event.
- Smallest code: `qbui_core` `src/input.c3:533-534` and `src/menu.c3:136-147`; `src/workspace.c3` (`Workspace.edit` / `forward_edit_to_palette_input`).
- Workaround in qbed: `shortcut:` removed; `Workspace.edit` keeps forwarding `Edit` menu actions to `palette.input` for macOS native menus, where the OS takes menu chords first.
- Fixed in qbui f543f3d (`fix/menu-keys-after-focused-element`): `App.key` offers a chord to the focused element first and runs the menu item only when no handler took it, and disabled menu items take no key.

### No window minimize or maximize API

- Step: 2
- Tried: Wiring the custom title bar's minimize and maximize/restore buttons on Linux and Windows (`Titlebar.NONE`) through `Cx` / `Surface`.
- Got: `Surface` (`qbui_core` `src/platform.c3`) only exposes `close()` (via `cx.close_window()`), with no API to minimize, maximize/restore, or query whether a window is maximized.
- Expected: Cross-platform window state actions on `Cx` / `Surface` (such as `cx.minimize_window()`, `cx.toggle_maximize()`, `cx.window_maximized()`) implemented in the platform backends so frameless (`Titlebar.NONE`) title bars work on Linux and Windows without platform code in apps.
- Smallest code: `qbui_core` `src/platform.c3:211-256` (`interface Surface`) and `src/workspace.c3` (`render_title_bar`).
- Workaround in qbed: removed; `render_title_bar` now wires Minimize to `cx.minimize_window()` and Maximize to `cx.toggle_maximized()`.
- Fixed in qbui bf1248d: `cx.minimize_window()` and `cx.toggle_maximized()` (zoom on macOS; no query of the maximized state).

### Bundled icon set lacks file, folder, sidebar and window-control icons

- Step: 2
- Tried: Drawing folder, open-folder, file, sidebar, and window maximize/restore icons from qbui's `IconName`.
- Got: `IconName` only ships 8 primitives (`CHECK`, `CLOSE`, `PLUS`, `MINUS`, `CHEVRON_UP`, `CHEVRON_DOWN`, `CHEVRON_LEFT`, `CHEVRON_RIGHT`).
- Expected: A broader bundled icon set in qbui covering common editor/workspace chrome (folder, open folder, file, sidebar/panel, maximize/restore) so qbed and kit candidates can drop their inline SVGs.
- Smallest code: `qbui_core` `src/icon.c3:35-58` (`IconName`), `src/icons.c3`.
- Workaround in qbed: removed (`src/icons.c3` deleted and inline icon enums removed from `src/kit_candidates/file_tree.c3` and `src/kit_candidates/title_bar.c3`).
- Fixed in qbui 5e96ecd: qbui ships Lucide icons as `qbui::Lucide` (`FOLDER`, `FOLDER_OPEN`, `FILE`, `FILE_CODE`, `PANEL_LEFT`, `PANEL_BOTTOM`, `SEARCH`, `X`, `DOT`, `SQUARE`, `COPY`, `MINUS`, `CHEVRON_RIGHT`, `CHEVRON_DOWN`, etc.).

### FileDialog cannot choose a folder

- Step: 2
- Tried: Adding a `File -> Open Folder…` menu command backed by `cx.choose_files(FileDialog, allocator)`.
- Got: `FileDialogKind` only has `OPEN` and `SAVE`, and `FileDialog` has no directory-selection flag or kind, so `cx.choose_files` can only pick files, not a workspace folder.
- Expected: A folder-picking mode on `FileDialog` (e.g. `FileDialogKind.FOLDER` or `bool directories`) wired to each platform backend (`NSOpenPanel.canChooseDirectories`, Windows `FOS_PICKFOLDERS`, Linux portal `directory`).
- Smallest code: `qbui_core` `src/file_dialog.c3:5-18` (`FileDialogKind` / `FileDialog`).
- Workaround in qbed: removed; `File -> Open Folder…` now uses `FileDialogKind.FOLDER`.
- Fixed in qbui b489097: `FileDialogKind.FOLDER` lets `cx.choose_files` choose folders (Windows uses the older folder tree, one folder).

### headless::@splitter cannot draw a 1px divider inside its 5px drag hit area

- Step: 2
- Tried: Giving the workspace sidebar `kit::Split` a Zed-like 1px divider line while keeping a 5px pointer drag target via a custom `SplitSkin` calling `headless::@splitter`.
- Got: `headless::SPLITTER` is fixed at `5` logical pixels and `headless::@splitter` emits a childless `cx.box` of that full width, so a skin can only paint a solid 5px bar rather than a 1px line inside a 5px hit box.
- Expected: Either a container form of `headless::@splitter` that accepts a body (to place a 1px line inside the drag box) or a configurable splitter thickness/visual-line option on `Split`.
- Smallest code: `qbui_kit` `src/headless/split.c3:7, 82-90` (`SPLITTER` and `@splitter`), `src/theme.c3` (`workspace_split_skin`).
- Workaround in qbed: removed; `workspace_split_skin` now draws the 1px divider directly inside `headless::@splitter`.
- Fixed in qbui f76f07f: `headless::@splitter` takes a body with `bool active` (hovered or dragging) so a skin can draw a thin line inside the 5px grip.

### Editor.look cannot follow theme changes

- Step: 1
- Tried: Giving `kit::Editor` a Zed-like look via `editor.look` (`kit::TextLook` with `own_box = true`, `box.bg = theme.background`, `caret = theme.primary`, `line_height = 1.5`) while switching themes with `app.follow_system_theme(LIGHT_THEME, DARK_THEME)` and `app.set_theme(...)`.
- Got: `Editor.look` stores fixed `Color` values on the entity rather than reading from `cx.theme()`, so the editor keeps its initial theme's colors after a theme switch or system appearance change. Updating `e.look` from the parent's `render` also lags by a frame whenever `Editor` has a lower entity slot index than its parent (as in `examples/editor`), because `App.frame` renders entities in slot order.
- Expected: A theme-aware look hook on `kit::Editor` (e.g. a callback `fn TextLook(Theme* t)` analogous to `skin` on headless components) or theme-token defaults so the editor look updates and transitions in lockstep with `cx.theme()`.
- Smallest code: `src/workspace.c3:35` and `src/workspace.c3:284` (`Workspace.render` rewriting `e.look` and `e.completion_look` from `cx.theme()`, relying on `Workspace` being created before `Editor`).
- Workaround in qbed: removed (was `shortcut:` comments in `src/workspace.c3`).
- Fixed in qbui 61c4bb7: set `editor.look_of` and `editor.completion_look_of` (and `text_field.look_of`) to a `fn TextLook(Theme* theme)`; the component remakes its look from the current theme on each render, so the creation order no longer matters.

### Modal dialogs leak keys and text to views behind them

- Step: 1
- Tried: Showing `kit::@dialog` for the unsaved-changes close confirmation while `kit::Editor` holds keyboard focus.
- Got: Although `headless::@modal` uses `PopupSide.COVER` (and `popup.c3` notes "a dialog keeps the keys"), `App.key` only checks `under_top_cover` for `takes_tab`, and `App.text` does not check it at all. Typing characters or pressing editing keys while the dialog is open still goes into the focused `Editor` behind the modal scrim.
- Expected: While a `PopupSide.COVER` popup is open, `App.key` and `App.text` should not dispatch events to focused elements outside the top cover popup.
- Smallest code: `src/workspace.c3:309` (`begin_confirmation`) and `test/qbed_test.c3:166` (typing while the close dialog is open).
- Workaround in qbed: removed (was `shortcut:` comment in `src/workspace.c3`).
- Fixed in qbui 9e3b502: while a covering popup such as a dialog is open, keys and text go to it instead of the focused element behind it; the `cx.blur()` / refocus workaround can go.

### No public close request for headless tests

- Step: 1
- Tried: Testing `cx.guard_close` and the unsaved-changes confirmation dialog in `test/` without opening a window, the same way `app.pointer`, `app.key`, `app.text` and `app.scroll` drive input.
- Got: `ask_close` in `qbui_core` (`closing.c3`) is `@private`, and `App` exposes no public method to trigger a window close request in headless tests.
- Expected: A public test driver such as `app.request_close()` that runs the same close-guard path as a `CLOSE` event from the platform.
- Smallest code: `test/qbed_test.c3:159` (`app.queue(app.window.close_guard)`).
- Workaround in qbed: removed (was `shortcut:` comments in `test/qbed_test.c3`).
- Fixed in qbui 8dc027c: `app.request_close()` asks to close the current window (or the one given) through its close guard, as the close button does.

### Editor line numbers are left-aligned in the gutter

- Step: 1
- Tried: Styling `kit::Editor` with `TextLook` for a quiet Zed-like code editor layout.
- Got: `Editor.render` places each line number in a fixed-width `gutter` box with `cx.text(..., { .w = gutter, .nowrap = true })` without right alignment, so single-digit line numbers (`1`–`9`) sit on the left edge instead of aligning over the ones column of `10`+.
- Expected: Right-aligned line numbers in `kit::Editor`'s gutter (or a horizontal text alignment / gutter alignment option).
- Smallest code: `qbui_kit` `src/editor.c3:808-812`.
- Workaround in qbed: none.
- Fixed in qbui 7c64d9b: the editor right-aligns its line numbers.
