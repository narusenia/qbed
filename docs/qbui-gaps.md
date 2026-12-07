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

## Open

### FileDialog cannot choose a folder

- Step: 2
- Tried: Adding a `File -> Open Folder…` menu command backed by `cx.choose_files(FileDialog, allocator)`.
- Got: `FileDialogKind` only has `OPEN` and `SAVE`, and `FileDialog` has no directory-selection flag or kind, so `cx.choose_files` can only pick files, not a workspace folder.
- Expected: A folder-picking mode on `FileDialog` (e.g. `FileDialogKind.FOLDER` or `bool directories`) wired to each platform backend (`NSOpenPanel.canChooseDirectories`, Windows `FOS_PICKFOLDERS`, Linux portal `directory`).
- Smallest code: `qbui_core` `src/file_dialog.c3:5-18` (`FileDialogKind` / `FileDialog`).
- Workaround in qbed: `shortcut:` comment in `src/workspace.c3` (`set_menus`); workspace folders are opened via the CLI argument (`qbed <dir>`).

### Bundled icon set lacks file, folder and sidebar icons

- Step: 2
- Tried: Drawing folder, open-folder, file, and sidebar toggle icons in the workspace file tree and tab strip from qbui's `IconName`.
- Got: `IconName` only ships 8 primitives (`CHECK`, `CLOSE`, `PLUS`, `MINUS`, `CHEVRON_UP`, `CHEVRON_DOWN`, `CHEVRON_LEFT`, `CHEVRON_RIGHT`).
- Expected: A broader bundled icon set in qbui covering common editor/workspace chrome (folder, open folder, file, sidebar/panel) so qbed can drop its inline SVGs.
- Smallest code: `qbui_core` `src/icon.c3:35-58` (`IconName`) and `src/icons.c3`.
- Workaround in qbed: `shortcut:` comment in `src/icons.c3` (`WorkspaceIcon` enum with inline SVGs).

### headless::@splitter cannot draw a 1px divider inside its 5px drag hit area

- Step: 2
- Tried: Giving the workspace sidebar `kit::Split` a Zed-like 1px divider line while keeping a 5px pointer drag target via a custom `SplitSkin` calling `headless::@splitter`.
- Got: `headless::SPLITTER` is fixed at `5` logical pixels and `headless::@splitter` emits a childless `cx.box` of that full width, so a skin can only paint a solid 5px bar rather than a 1px line inside a 5px hit box.
- Expected: Either a container form of `headless::@splitter` that accepts a body (to place a 1px line inside the drag box) or a configurable splitter thickness/visual-line option on `Split`.
- Smallest code: `qbui_kit` `src/headless/split.c3:7, 82-90` (`SPLITTER` and `@splitter`), `src/theme.c3` (`workspace_split_skin`).
- Workaround in qbed: `shortcut:` comment in `src/theme.c3` (`workspace_split_skin` paints the 5px splitter in `t.surface` and `render_editor_pane` draws a separate 1px `t.border` on pane 1's left edge).

## Fixed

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
