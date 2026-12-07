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

- `src/kit_candidates/file_tree.c3` — lazy-loading collapsible directory tree with dirs-first sorting, active-file highlight, and virtualized row rendering (`FileTree`, `TreeRow`, `FileTreeLook`, `file_tree`, `load`, `toggle`, `set_active`, `kit::on_change`); tests in `test/file_tree_test.c3`.
- `src/kit_candidates/tab_strip.c3` — horizontally-scrollable strip of closeable tabs built on `kit::headless::@tab` with modified marks, optional detail hints, close buttons, middle-click close, and an optional add button (`TabItem`, `TabStripLook`, `@tab_strip`); tests in `test/tab_strip_test.c3`.
- `src/kit_candidates/title_bar.c3` — draggable custom window title bar matching the tab strip height, with macOS `TRANSPARENT` traffic-light placement and Linux/Windows `NONE` minimize/maximize/close buttons (`TitleBarOptions`, `platform_titlebar`, `platform_traffic_lights`, `platform_title_bar_options`, `title_bar`); tests in `test/title_bar_test.c3`.
- `src/kit_candidates/confirm_dialog.c3` — modal confirmation prompt built on `kit::@dialog` with title, body message, optional left-aligned destructive action, and cancel/confirm buttons (`ConfirmDialogOptions`, `confirm_dialog`); tests in `test/confirm_dialog_test.c3`.
- `src/kit_candidates/fuzzy.c3` — case-insensitive subsequence fuzzy matcher and ranker with affine-gap scoring, path/word/camelCase boundary bonuses, basename preference, and match byte offsets (`FuzzyMatch`, `FuzzyRank`, `fuzzy_match`, `fuzzy_rank`); tests in `test/fuzzy_test.c3`.
- `src/kit_candidates/command_palette.c3` — modal fuzzy command palette / quick picker built on `kit::TextField`, `headless::@modal`, `cx.@uniform_list`, and `qbui::Lucide.SEARCH`, with keyboard navigation (`Up`/`Down`/`Ctrl+P`/`Ctrl+N`/`PageUp`/`PageDown`/`Enter`/`Escape`), matched-character accent highlighting, disabled rows, backdrop click dismiss, and platform shortcut formatting (`PaletteItem`, `CommandPaletteLook`, `CommandPalette`, `command_palette`, `on_palette_dismiss`, `format_chord`); tests in `test/command_palette_test.c3`.

## Open

### Menu bar intercepts chords before focused elements and swallows disabled items

- Step: 3
- Tried: Pressing standard editing shortcuts (`primary+a`, `primary+c`, `primary+x`, `primary+v`, `primary+z`) inside a focused `kit::TextField` inside the modal `CommandPalette` while the application menu bar defines `Edit -> Select All`, `Copy`, `Cut`, `Paste`, `Undo`, `Redo` with those chords.
- Got: `App.key` (`qbui_core` `src/input.c3:534`) runs `menu_key` before element key handlers (contrary to `docs/reference/elements.md:153`, which says the App runs a menu item when no element took the key), and `menu_key` (`qbui_core` `src/menu.c3:136-147`) returns `true` for every matching chord even when `item.disabled` is `true`. As a result, disabling `Edit` menu items while a modal is open swallows `primary+a/c/x/v/z` before `TextField` can handle them, and leaving them enabled dispatches them to the menu handler (targeting the background `Editor`) instead of the focused `TextField`.
- Expected: Key events should be offered to the focused element (especially inside a `PopupSide.COVER` modal) before falling through to `menu_key`, or disabled menu items should not consume the key event.
- Smallest code: `qbui_core` `src/input.c3:533-534` and `src/menu.c3:136-147`; `src/workspace.c3` (`Workspace.edit` / `forward_edit_to_palette_input`).
- Workaround in qbed: `shortcut:` comment in `src/workspace.c3` (`Workspace.edit`); `Edit` menu items remain enabled while the command palette is open and `Workspace.edit` forwards `UNDO`/`REDO`/`CUT`/`COPY`/`PASTE`/`SELECT_ALL` to `palette.input`.

## Fixed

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
