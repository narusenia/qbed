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

### App.free joins background tasks before freeing entities

- Step: 5
- Tried: Reading `Content-Length` framed LSP messages from `ccu-lsp`'s captured stdout pipe (`std::os::process`) with qbui's `Handle.spawn` (one worker task reading one frame at a time and returning it to `Workspace.update`, which handles it and spawns the next read), and shutting down `ccu-lsp` in `Workspace.free()`.
- Got: `App.free` (`qbui_core` `src/app.c3:181-182`) calls `self.end_tasks()` (joining all running `Handle.spawn` threads) *before* calling `self.entities.free()` (which invokes `Workspace.free()`). When a `Handle.spawn` task is blocked in `Process.read_stdout` waiting for the next LSP message, `app.free()` deadlocks in `task.thread.join()` because the child process is never closed until `Workspace.free()` runs.
- Expected: Either a pre-shutdown hook / cancellation signal before `App.end_tasks()` joins tasks, or letting entities stop external resources (such as child processes or sockets) before waiting on their tasks to finish.
- Smallest code: `qbui_core` `src/app.c3:181-182` (`self.end_tasks(); self.entities.free();`), `src/main.c3:103` (`w.stop_lsp()` after `app.run()`), and `test/lsp_workspace_test.c3:132` (`defer ws.get(&app)!!.stop_lsp();`).
- Workaround in qbed: `shortcut:` in `src/main.c3:103` and `test/lsp_workspace_test.c3:132` — stops `ccu-lsp` explicitly right after `app.run()` (and before `app.free()` in tests, as well as before `cx.close_window()` in `Workspace.request_close`), so the child closes stdout and unblocks the in-flight `Handle.spawn` reader task before `App.end_tasks()` joins it.

### kit::Editor has no gutter markers

- Step: 5
- Tried: Showing per-line LSP error/warning/info/hint diagnostic icons with tooltips in `kit::Editor`'s line-number gutter.
- Got: `Editor.render` (`qbui_kit` `src/editor.c3:838-846`) renders only the right-aligned line number in a fixed `gutter`-wide box with `self.look.muted`, offering no gutter decoration callback, marker slot, or per-line click/hover hook.
- Expected: A gutter marker/decoration hook on `kit::Editor` (e.g. a per-row callback or line-marker table with severity color/icon and tooltip/click handler) drawn alongside line numbers inside the editor's own scroll list.
- Smallest code: `qbui_kit` `src/editor.c3:838-846` and `src/lsp_session.c3:911` (`render_diagnostic_gutter`).
- Workaround in qbed: `shortcut:` in `src/lsp_session.c3:911` — renders an external 18 px clipped `render_diagnostic_gutter` column beside `cx.view(active.editor)`, positioning each visible line's Lucide icon + `kit::@tooltip` from `ed.text_top + ed.rows.top(row) - ed.scroll.y`.

### TextRun lacks underline_color and wavy underline style

- Step: 5
- Tried: Drawing red/amber diagnostic underlines under erroneous C3 tokens while keeping tree-sitter syntax foreground colors intact.
- Got: `qbui::TextRun` (`qbui_core` `src/text.c3:223-228, 484-487`) only has `bool underline`, which draws a straight line in `run.color` (the token's foreground color), with no separate `Color underline_color` and no wavy/squiggly underline style.
- Expected: An independent `Color underline_color` (defaulting to `run.color` when zero) and optional underline style (straight / wavy) on `TextRun`.
- Smallest code: `qbui_core` `src/text.c3:223-228, 484-487` and `src/lsp_session.c3:1108` (`overlay_diagnostic_runs`).
- Workaround in qbed: `shortcut:` in `src/lsp_session.c3:1108` — splits syntax `TextRun`s over diagnostic byte ranges, setting `run.underline = true` and a severity-tinted `run.background` so errors remain clearly marked without overwriting syntax foreground colors.

### kit::Editor completion has no external provider API

- Step: 5
- Tried: Populating `kit::Editor`'s completion popup from async LSP `textDocument/completion` responses (with item kind, detail signature, `insertText`, and `textEdit` ranges) triggered by `Ctrl+Space` or `.` / `:`.
- Got: `Editor.matches` (`qbui_kit` `src/editor.c3:98-103` and `src/completion.c3:16-71`) is a `List{String}` populated solely by synchronous local word scanning in `Editor.complete()`, and `Editor.accept()` slices `self.matches[index][caret - start..]` assuming every completion starts with the exact word before the caret. There is no async completion provider hook, no structured completion item type (`label`, `detail`, `kind`, `insert_text`/`text_edit`), and no public API to open/close or supply completion items.
- Expected: A structured completion item API on `kit::Editor` (supporting external/async providers, trigger characters, item metadata, and range replacement) so the editor handles keyboard navigation and popup anchoring natively.
- Smallest code: `qbui_kit` `src/editor.c3:98-103`, `src/completion.c3:16-71`, and `src/lsp_session.c3:475, 846, 981`.
- Workaround in qbed: `shortcut:` in `src/lsp_session.c3:475, 846, 981` — disables `complete_words` and removes `COMPLETE` from C3 editors' `keymap`, temporarily strips `UP`/`DOWN`/`NEWLINE`/`TAB` from `ed.keymap` while the LSP popup is open so they propagate to `Workspace`, and renders a custom `cx.@popup` anchored at the computed caret position.

### kit::Editor has no pointer-hover or hover popup API

- Step: 5
- Tried: Triggering LSP `textDocument/hover` when resting the pointer over a symbol (and Cmd/Ctrl+clicking a symbol for Go to Definition) and showing a hover card anchored at the symbol.
- Got: `Editor.render` (`qbui_kit` `src/editor.c3:828-830`) attaches `on_pointer_down` and `on_pointer_move` (`Editor.drag`) directly to its `@list`, so ancestor elements never receive pointer moves over the editor (`qbui_core` `src/input.c3:189`). Furthermore `offset_at_point`, `line_layout`, and `reveal_primary` are `@private` in `qbui::kit`, and `Editor` exposes no pointer-hover callback, modifier-click callback, or hover popup hook.
- Expected: Public `Editor` helpers/callbacks for pointer hover (with byte offset / line+column after a dwell delay), modifier-click navigation, caret reveal (`reveal_primary`), and anchored hover popups.
- Smallest code: `qbui_kit` `src/editor.c3:669-761, 828-830` and `src/lsp_session.c3:1046` (`render_lsp_hover_popup`).
- Workaround in qbed: `shortcut:` in `src/lsp_session.c3:1046` — triggers LSP hover via keyboard (`primary+k`), menu bar, command palette, or editor context menu (and Go to Definition via `F12`, menu, palette, or context menu), computing the caret anchor from `Editor`'s public `text_left`/`text_top`/`rows`/`scroll` fields and rendering a scrollable `cx.@popup`.

## Fixed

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
