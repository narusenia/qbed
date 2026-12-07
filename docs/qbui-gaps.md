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

- `src/kit_candidates/jsonrpc.c3` — incremental `Content-Length` framing decoder (`FrameReader.init`/`feed`/`next_frame`/`free`), message encoder (`frame_message`), and JSON string escaping (`append_json_string`); takes no qbed types; tests in `test/jsonrpc_test.c3` (5 tests).
- `src/kit_candidates/lsp_client.c3` — generic Language Server Protocol client over stdio (`LspClient`, `start`, `stop`, `read_next_frame`, `process_frame`, `did_open`/`did_change`/`did_save`/`did_close`, `request_completion`/`request_definition`/`request_hover`, `path_to_uri`/`uri_to_path`, `utf16_col_to_byte`/`byte_to_utf16_col`, and JSON-RPC builders/decoders for diagnostics, completion, definition and hover); takes no qbed types; tests in `test/lsp_client_test.c3` (4 tests, including live `ccu-lsp`).

## Open

### kit::Dock cannot host dynamic, closable document tabs

- Step: 6
- Tried: Letting open file tabs participate in docking (dragging a file tab to split editors side-by-side or across groups, and unifying document tabs with dock groups instead of nesting `kit::@tab_strip` inside a static `"Editor"` panel).
- Got: `kit::Dock` (`qbui_kit` `src/headless/dock.c3:27-32, 102-108, 284-295`) only supports static, permanently registered panels: `Dock.add` stores non-owning `id`/`title` slices with no `remove`, `rename`, or `close` callback; groups draw a plain non-scrolling row of text labels with no close button, middle-click close, modified dot, detail label, or `+` button; and `Dock.load` re-inserts every registered panel, with no concept of an empty editor group when all file tabs are closed.
- Expected: Dynamic closable tabs on `kit::Dock` (add/remove/update title, `on_close` / middle-click close, modified/detail/icon chrome, horizontal tab-strip scrolling, and keeping an empty editor group or domain separation between tool panels and document panes) so file tabs can be dragged to split and rearrange editors natively.
- Smallest code: `qbui_kit` `src/headless/dock.c3:27-32, 102-108, 284-295` and `src/workspace.c3` (`render_editor_pane` / `render_tab_bar`).
- Workaround in qbed: `shortcut:` comment in `src/workspace.c3` (`render_editor_pane` keeps open files in a single `kit::@tab_strip` inside the static `"editor"` dock panel).

### No file-watching API in qbui

- Step: 7
- Tried: Watching qbed's config folder (`themes.json` and `keymap.json`) for external edits so theme and keymap changes reload automatically without polling or writing OS-specific kqueue/inotify/ReadDirectoryChangesW code in qbed.
- Got: qbui exposes no file-watching API (`Platform`, `App`, `Cx`, and `qbui::kit` have no watcher handle or file-change event yet).
- Expected: Cross-platform file/directory watching in qbui delivering debounced change notifications to entities so apps stay idle until watched files change.
- Smallest code: `src/settings.c3` (`Settings.has_disk_changes`, `probe_file_stamp`), `src/workspace.c3` (`create_workspace` starting `SETTINGS_POLL_INTERVAL`), and `src/lsp_session.c3` (`Workspace.update` handling `POLL_SETTINGS`).
- Workaround in qbed: `shortcut:` comment in `src/workspace.c3` (periodic 1 s timer polling `file::last_modified`, `file::get_size`, and content hash of `themes.json` and `keymap.json`, plus immediate reload when saving those files inside qbed and a `Settings: Reload Settings` command).

### kit::Editor completion popup has no max height, scroll region, or detail truncation

- Step: 7
- Tried: Displaying LSP completions from `ccu-lsp` when there are many candidates or long C3 function signatures in `kit::Completion.detail`.
- Got: `completion_popup` (`qbui_kit` `src/completion.c3:153-193`) stacks all `self.matches` (up to `COMPLETION_LIMIT = 20`) vertically with no `max_h` or `Scroll`, and renders `item.detail` with `.nowrap = true` and no `.ellipsis = true` or default `max_w`. Long signatures stretch the popup wider than the editor (pinning it to the left edge), and 20 rows cover nearly half the window with no keyboard scroll-into-view.
- Expected: A bounded, scrollable completion popup (`max_h` + `Scroll` keeping `self.chosen` in view on Up/Down/PageUp/PageDown) with bounded `max_w` and `.ellipsis = true` on `item.detail` (and `item.label`) so long signatures truncate cleanly without stretching or clipping mid-glyph.
- Smallest code: `qbui_kit` `src/completion.c3:153-193`, `src/theme.c3` (`completion_look`), and `src/lsp_session.c3` (`MAX_VISIBLE_COMPLETIONS`, `format_completion_detail`, `collect_matching_completions`).
- Workaround in qbed: `shortcut:` comment in `src/lsp_session.c3` (caps visible completions to `MAX_VISIBLE_COMPLETIONS = 10` and truncates `detail` to `MAX_COMPLETION_DETAIL_CHARS = 38` with `"…"`), paired with `max_w = 440` and `clip = true` in `src/theme.c3` (`completion_look`).

### Focused element loses focus when Dock or sibling layout changes

- Step: 7
- Tried: Keeping keyboard focus on the active `kit::Editor` when toggling a dock panel (`Cmd/Ctrl+B` hiding the Files sidebar, `Cmd/Ctrl+J` opening Problems) or opening/closing an inline bar above the editor.
- Got: `Element.key()` (`qbui_core` `src/element.c3:34-49`) hashes every ancestor up to the window root even when `Style.key` is set on the element, and `App.focused_element` (`qbui_core` `src/focus.c3:62-71`) drops focus when `find_focusable(root, window.focus_key)` returns `null`. Collapsing or expanding a `kit::Dock` split changes the ancestor path of the center `Editor`, silently unfocusing the editor after toggling the sidebar.
- Expected: Either `Style.key` scoping `Element.key()` (or an entity-local focus key / fallback to `first_focusable_of(root, focus_index)` when `focus_key` no longer matches an element of the still-live focused entity) so rearranging sibling panels does not drop keyboard focus.
- Smallest code: `qbui_core` `src/element.c3:34-49`, `src/focus.c3:62-71`, and `src/workspace.c3` (`Workspace.render`, `workspace_layout_focus_sig`).
- Workaround in qbed: `shortcut:` comment in `src/workspace.c3` (`Workspace.render` resets `cx.app.window.focus_key = 0` whenever `workspace_layout_focus_sig` detects a dock or inline-bar layout shift so `App.focused_element` re-binds to the focused entity).

### Scroll bars cannot auto-hide while resting or be hidden

- Step: 7
- Tried: Hiding the horizontal scrollbar on the document tab strip (`kit::@tab_strip`) and vertical scrollbars on idle panels (`Problems`, `Output`, `Editor`) until hovered or scrolled, so narrow strips like the 26px tab bar do not permanently display a gray bar across the bottom of tabs.
- Got: `push_scroll_bars` (`qbui_core` `src/draw.c3:169-183`) treats `scroll_bar.color.a == 0` as "fall back to default `SCROLL_BAR_COLOR` (alpha 140)" instead of hidden, has no auto-hide / fade-on-idle mode, and `kit::@tab_strip` (`qbui_kit` `src/tab_strip.c3:42`) hardcodes an always-visible scrollbar color.
- Expected: An auto-hide option (or `scroll_bar.auto_hide` / `hidden`) on `ScrollBar` so scroll thumbs appear while scrolling or hovering and fade out at rest, plus honoring an explicitly transparent/hidden scrollbar on `kit::@tab_strip`.
- Smallest code: `qbui_core` `src/draw.c3:169-183`, `qbui_kit` `src/tab_strip.c3:42`, and `src/workspace.c3` (`render_tab_bar`, `render_problems_panel`, `render_output_panel`).
- Workaround in qbed: `shortcut:` comment in `src/workspace.c3` (`render_tab_bar`, `render_problems_panel`, and `render_output_panel` track `on_hover` and pass `alpha(1)` when resting so the thumb is effectively invisible until hovered).

## Fixed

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
