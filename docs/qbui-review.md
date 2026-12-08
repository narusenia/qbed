# qbui review — from qbed as a real application

Review of qbui (`main` at `554963b`, post-ADR-0042 API cleanup) from the perspective of building and maintaining qbed (`main` at `06c188e`). Findings are grouped into the three review areas and ranked within each section by how much they would help an app author (**High**, **Medium**, **Low**).

Overall impression: after ADR-0042, the core model (entities, handles, `Cx` as the app's door, `handle.on_change`, `handle.@change`, `look_of`, `Handle.watch`, and `App.step`/`press`/`click` headless tests) feels cohesive and productive. qbed now compiles with zero `cx.app` accesses and zero deprecation warnings. The remaining friction is concentrated in keymap customization, streaming child processes (LSP), a few small `Cx`/`Dock`/`TextRun` gaps, stale doc comments, and the pieces needed to publish qbed with a git dependency and 3-OS CI.

---

## 1. APIs that felt verbose, surprising, or easy to misuse

### 1.1 [High] `Keymap` lacks unbind/remove, `Chord` lacks `==`, default editor bindings are private, and `TextAction` has no string lookup

- **Where it hurt in qbed**:
  - `src/settings.c3:55-93` — 32-entry manual `EDITOR_ACTION_NAMES` table mapping JSON action names (`"left"`, `"delete_word_right"`, `"complete"`, ...) to `kit::TextAction`.
  - `src/settings.c3:196-199` — allocates and immediately frees a throwaway `kit::Editor` (rope buffer, selections, lists, keymap) just to copy qbui's private `DEFAULT_EDITOR_KEYS` so `keymap.json` reloads can rebuild from defaults.
  - `src/settings.c3:248-280`, `src/settings.c3:768-787` — hand-written `chords_equal(Chord a, Chord b)`, `remove_editor_chord`, and `remove_editor_action_chord` mutating `ed.keymap.bindings` directly because `Keymap` only has `bind` and `lookup`.
- **Why it hurts**: Any app offering user-configurable keybindings (`keymap.json` overrides and `null` unbinds) has to bypass `Keymap`'s public API and mirror `TextAction`'s variants by hand.
- **Concrete fix**:
  1. Add `fn bool Chord.equals(self, Chord other) @operator(==)` in `libs/core/src/keymap.c3`.
  2. Add `Keymap.unbind(Chord)`, `Keymap.unbind_action(Chord, Action)`, and `Keymap.clear()`.
  3. Expose `kit::reset_editor_keymap(keymap::Keymap{TextAction}* km)` (and/or `kit::DEFAULT_EDITOR_KEYS`).
  4. Give `TextAction` an associated name (`enum TextAction : (String key_name)`) so `kit::TextAction::lookup_field(key_name, name)` works without a mirror table.

### 1.2 [High] `kit::lsp::LspClient` requires ~100 lines of `Handle.spawn` + session-counter + `stop()` plumbing and discards `stderr`

- **Where it hurt in qbed**:
  - `src/lsp_session.c3:18-54` — custom `WorkspaceMsg`, `LspReadJob`, and monotonic `session` counter to discard stale worker replies after restarts.
  - `src/lsp_session.c3:153-191`, `src/lsp_session.c3:405-413` — manual single-flight `cx.spawn(&read_lsp_frame_task, ...)` loop, `Workspace.stop` hook, and EOF handling.
  - `src/lsp_session.c3:367` — `lsp::start({ "ccu-lsp" }, root, mem)` accepts no `cwd`, `env`, or stderr sink (`stderr_drain_main` in `../qbui/libs/kit/src/lsp.c3` silently throws away stderr, hiding language-server crash diagnostics from qbed's Output panel).
- **Why it hurts**: `Handle.watch` delivers `FileChange` directly to an entity method with automatic cleanup on entity release and `App.free`. By contrast, `kit::lsp` leaves every app to write the same multi-threaded frame pump and loses stderr logs when a server misbehaves.
- **Concrete fix**:
  - Add an entity-integrated subscription helper (e.g. `handle.watch_lsp(ctx, client, &T.on_lsp_event)` or an `LspSession` helper) modeled on `Handle.watch` so apps receive `LspEvent`s directly in a handler and cleanup happens automatically on release / `App.free`.
  - Add optional `cwd:`, `env:`, and stderr forwarding (e.g. an `LspEventKind.STDERR` event or log line) to `lsp::start`.

### 1.3 [High] `Cx.request_close()` is missing, forcing title bar close buttons and commands to bypass `cx.guard_close`

- **Where it hurt in qbed**:
  - `src/workspace.c3:578-595` (`Workspace.request_close`), `src/workspace.c3:1183` (`cx.guard_close`), `src/workspace.c3:1530` (`render_title_bar`).
- **Why it hurts**: `App.request_close(&self, Window* w = null)` exists (`../qbui/libs/core/src/closing.c3:79`), and both `docs/reference/app.md:71` and `docs/reference/components.md:286` instruct title bar close handlers to call `app.request_close()`. Inside a handler, however, an app only has `Cx*`, so it cannot invoke the close-guard path through `Cx` without touching `cx.app` or duplicating the guard logic.
- **Concrete fix**: Add `fn void Cx.request_close(&self) => self.app.request_close(self.window());` in `libs/core/src/closing.c3` and point the reference docs to `cx.request_close()`.

### 1.4 [Medium] Native macOS Edit menu chords bypass focused `TextField`s inside modals and inline bars

- **Where it hurt in qbed**:
  - `src/workspace.c3:629-650` (`Workspace.edit` explicitly checks `palette_open`, `find_open && cx.focused(self.find_input)`, and `goto_open && cx.focused(self.goto_input)` to forward `Undo`/`Redo`/`Cut`/`Copy`/`Paste`/`Select All`).
- **Why it hurts**: On Linux/Windows and headless tests, `App.key` offers chords to the focused element first, so `Cmd/Ctrl+A/C/V/X/Z` automatically hit whichever `TextField` or `Editor` is focused. On macOS (`MenuSupport.NATIVE_KEYS`), `NSMenu` intercepts menu chords first, so every app with more than one text input has to maintain a manual focus-routing cascade inside its Edit menu handler.
- **Concrete fix**: Provide a `kit` or `Cx` helper (e.g. `kit::act_on_focused(cx, action)` or routing standard macOS Edit menu actions to a focused `TextField`/`Editor` when registered) so apps do not have to enumerate every text field handle in their Edit menu handler.

### 1.5 [Medium] `Dock` document activation uses `set_hidden(panel, false)` and `Dock.load` discards the active document

- **Where it hurt in qbed**:
  - `src/workspace.c3:346`, `src/workspace.c3:431`, `src/workspace.c3:556`, `src/workspace.c3:585`, `src/workspace.c3:717`, `src/workspace.c3:1495` — six places call `d.set_hidden(panel, false)` to activate a document tab even though documents can never be hidden (`../qbui/libs/kit/src/headless/dock.c3:236`).
  - `src/workspace.c3:692-699` (`Workspace.reset_layout`) — `d.load(DEFAULT_LAYOUT)` unconditionally resets `d.active` to the first document in the home group (`../qbui/libs/kit/src/headless/dock.c3:1281`), forcing qbed to save `active_panel` and re-activate it afterward.
- **Why it hurts**: `Dock.show(&self, Cx* cx, int panel)` requires `Cx*` and fires `on_change`, while `d.set_hidden(panel, false)` is unintuitive as a document-activation API. And resetting a layout shouldn't silently switch the user's active file.
- **Concrete fix**: Add `fn void Dock.activate(&self, int panel)` (no `Cx*`, shows `panel` in its group and sets `active` for documents without firing `on_change`), and have `read_layout` keep the previous `d.active` when that document is still open and not explicitly overridden by the layout.

### 1.6 [Medium] `TextRun` has no overlay/merge helper for layering highlights

- **Where it hurt in qbed**:
  - `src/find_bar.c3:424-464` (`apply_bg_span_to_runs`, 40 lines) and `src/lsp_session.c3:972-1013` (`apply_span_to_runs`, 42 lines) — two nearly identical interval-splitting functions.
- **Why it hurts**: `cx.styled_text` requires `TextRun[]` to be sorted and non-overlapping. Any code editor that layers syntax tokens, search match backgrounds, and diagnostic underlines has to reimplement interval splitting and attribute merging (with easy off-by-one and sort-order bugs).
- **Concrete fix**: Add `qbui::overlay_run(List{TextRun}* runs, TextRun overlay)` in `libs/core/src/text.c3` that splits overlapping runs and merges non-zero style fields (`color`, `background`, `underline`, `wavy`, `underline_color`) while preserving sorted, disjoint invariants.

### 1.7 [Medium] `App.follow_system_theme` does not refresh `App.theme` when `platform == null`

- **Where it hurt in qbed**:
  - `src/workspace.c3:1587-1592` (`apply_loaded_themes` must call `cx.set_theme(..., qbui::ms(0))` *before* `cx.follow_system_theme(...)` so headless settings-reload tests observe the new colors).
  - `test/settings_test.c3:36-37` (must call `app.set_theme` before `app.follow_system_theme`).
- **Why it hurts**: When a platform is running, `follow_system_theme(light, dark)` updates `self.theme` immediately (`../qbui/libs/core/src/theme.c3:117`). Without a platform (tests), it only stores `system_themes`, creating a subtle divergence between live app behavior and headless tests.
- **Concrete fix**: When `!self.platform`, have `follow_system_theme` immediately call `move_theme(self, self.theme.dark ? dark : light, (Duration)0)` (and optionally expose `app.set_system_dark(bool)` for testing OS appearance flips headlessly).

### 1.8 [Medium] `Handle.watch` lacks a `Cx.watch` sibling

- **Where it hurt in qbed**:
  - `src/workspace.c3:63`, `src/workspace.c3:186-195` (and `../qbui/docs/reference/entities.md:193-194`, which has to write `entity::Handle{Workspace} me = entity::current(cx); me.watch(cx, ...)`).
- **Why it hurts**: `Cx` already provides `cx.spawn`, `cx.send_after`, `cx.send_every`, and `cx.unwatch`; omitting `cx.watch` breaks the symmetry and forces entities starting a watch from a handler to fetch `entity::current{T}(cx)` or cache `self.handle`.
- **Concrete fix**: Add `macro WatchId? Cx.watch(&self, String path, method, bool recursive = false, Duration debounce = WATCH_DEBOUNCE)` alongside `Cx.unwatch`.

### 1.9 [Low] Headless drag-and-drop tests require a 7-line manual pointer/step/notify dance

- **Where it hurt in qbed**:
  - `test/dock_test.c3:138-146` and `test/dock_test.c3:347-355` (`POINTER_DOWN`, two `POINTER_MOVE` + `step` pairs so drop zones get laid out after `DRAG_THRESHOLD`, `POINTER_UP`, `step`, `dock.notify`, `step`).
- **Why it hurts**: `libs/core/src/testing.c3` made clicks, keys, and typing one-liners (`app.click`, `app.press`, `app.type_text`), leaving drags noticeably verbose and brittle.
- **Concrete fix**: Add `fn void App.drag(&self, float x0, float y0, float x1, float y1)` and `fn void App.drag_element(&self, Element* from, float x1, float y1)` to `libs/core/src/testing.c3`.

### 1.10 [Low] `kit::title_bar` cannot host custom action buttons without dropping to `headless::@title_bar`

- **Where it hurt in qbed**:
  - `src/workspace.c3:1515-1570` (`render_title_bar` uses `headless::@title_bar` and manually re-renders the folder icon, title, detail, modified dot, spacer, and Quick Open / Command Palette buttons).
- **Why it hurts**: Most desktop apps put search triggers or toolbar buttons in their custom title bar. Today, adding a single button requires switching from `kit::title_bar(..., look_of:)` to `headless::@title_bar` and recreating the kit's title/detail/modified layout.
- **Concrete fix**: Add `kit::@title_bar(cx, bar, look_of: ...)` that renders the title/detail/modified chrome with `look_of` and yields a body for trailing controls.

### 1.11 [Low] `kit::FileTree` has no `refresh()` or configurable ignored-entry list

- **Where it hurt in qbed**:
  - `src/commands.c3:193-195` (qbed's quick file search skips `.git`, `build`, `out`, `node_modules`, `.DS_Store`, whereas `kit::FileTree` hardcodes `.git` and `.DS_Store` in `../qbui/libs/kit/src/headless/file_tree.c3:167` and has no `refresh()` that preserves expanded folders when files are created or deleted on disk).
- **Concrete fix**: Add `FileTree.refresh()` (re-reading expanded directories in place) and an optional `ignore_of` callback or `ignored` name list.

---

## 2. Docs and `<* *>` comments that disagree with actual behavior

All line numbers verified against qbui `554963b`.

### 2.1 [High] `load_system_font` docs claim system font lookup is macOS-only, contradicting Linux & Windows implementations

- **Where**:
  - `../qbui/libs/core/src/text.c3:87`: `NOT_FOUND when no installed font has that name; only macOS looks installed fonts up for now.`
  - `../qbui/docs/reference/app.md:136`: `Only macOS looks installed fonts up for now`
- **Actual behavior**: `../qbui/libs/text/src/system_linux.c3:62` (fontconfig) and `../qbui/libs/text/src/system_windows.c3` (DirectWrite) both implement `system::find`, `system::ui`, and `system::for_text`, and `../qbui/README.md:11` documents full 3-OS system font support.
- **Concrete fix**: Update `libs/core/src/text.c3:87` and `docs/reference/app.md:136` to state that macOS (CoreText), Linux (fontconfig), and Windows (DirectWrite) all resolve installed fonts.

### 2.2 [High] `DockPanel` and `Dock.free` `<* *>` comments contradict `Dock.add` on string ownership

- **Where**:
  - `../qbui/libs/kit/src/headless/dock.c3:38-39`: `A tool panel's strings are kept, not copied; a document's are the dock's copies.`
  - `../qbui/libs/kit/src/headless/dock.c3:179`: `Free the dock's lists and its copies of the documents' strings; the tool panels' ids and titles are the caller's.`
- **Actual behavior**: `Dock.add` (`dock.c3:194-200`, changed in `37bf4fa`) copies both `id` and `title` (`id.copy(a)`, `title.copy(a)`), and `Dock.free` frees every panel's strings. `Dock.add`'s own doc comment (`dock.c3:191-192`) already says `The dock copies the strings, as open does.`, directly contradicting lines 38–39 and 179 in the same file.
- **Concrete fix**: Update `dock.c3:38-39` and `dock.c3:179` to reflect that `Dock` owns copies of all panel strings.

### 2.3 [High] `Editor` struct doc comment says "Lines do not wrap." when wrapping is enabled by default

- **Where**: `../qbui/libs/kit/src/editor.c3:40-41`: `Lines do not wrap.`
- **Actual behavior**: `Editor.wrap` (`editor.c3:64`) says `lines wrap at the editor's width; on by default`, `kit::editor()` (`editor.c3:109`) sets `.wrap = true`, and `docs/reference/elements.md:98` confirms wrapping is on by default.
- **Concrete fix**: Update `libs/kit/src/editor.c3:40-41` to say lines wrap by default (`wrap = false` disables wrapping).

### 2.4 [Medium] `elements.md` says a press outside a popup reaches the element under it as a pointer event, but `input.c3` consumes it

- **Where**: `../qbui/docs/reference/elements.md:131`: `The press still reaches the element under it as a pointer event, but does not click it, as with the OS's menus`
- **Actual behavior**: `../qbui/libs/core/src/input.c3:126-139` computes `bool dismissed = event.kind == POINTER_DOWN && root && dismiss_outside(self, root, hit);` and guards `if (!dismissed) pointer_to_handlers(self, event, root, hit);`, `drag_thumb`, `track_drag`, `focus_at`, and `clickable`. Its own comment (`input.c3:126`) says `a press that closes a popup only closes it`.
- **Concrete fix**: Update `docs/reference/elements.md:131` to say the dismissing press is consumed and does not reach pointer or click handlers underneath.

### 2.5 [Medium] `elements.md` says event handlers only take a method of the rendering entity, contradicting `input.md` and `handlers.c3`

- **Where**: `../qbui/docs/reference/elements.md:194`: `The handlers that get an event (on_hover, the pointer ones, on_scroll, on_key_down, on_key_up, on_text) take only a method of the rendering entity, which gets the event as its last parameter.`
- **Actual behavior**: `../qbui/libs/core/src/handlers.c3:199-201` and `../qbui/docs/reference/input.md:131` both support passing another entity's handle first (`cx.on_pointer_down(self.dock, &Dock.drag, i)`).
- **Concrete fix**: Update `docs/reference/elements.md:194` to match `input.md:131`.

### 2.6 [Medium] `components.md` and `app.md` tell title bar close handlers to call `app.request_close()`

- **Where**:
  - `../qbui/docs/reference/components.md:286`: `The handlers call cx.minimize_window(), cx.toggle_maximized() and app.request_close().`
  - `../qbui/docs/reference/app.md:71`: `Its buttons call cx.minimize_window(), cx.toggle_maximized() (zoom on macOS) and app.request_close() or cx.close_window().`
- **Actual behavior**: Handlers receive `Cx*`, not `App*`, and `Cx.request_close()` does not exist (see 1.3).
- **Concrete fix**: Add `Cx.request_close()` and update both doc lines to `cx.request_close()`.

### 2.7 [Low] Leftover pre-ADR-0042 wording in headless `<* *>` comments and `app.md`

- **Where**:
  - `../qbui/libs/kit/src/headless/file_tree.c3:20-21` (`listen with the styled kit's on_change`) and `../qbui/libs/kit/src/headless/command_palette.c3:70` (`wired via the styled kit's on_change`) — `on_change` is now a method on `entity::Handle{T}` right in `headless`, not a free function in the styled kit.
  - `../qbui/libs/kit/src/headless/modal.c3:8`, `../qbui/libs/kit/src/dialog.c3:8-9, 33`, and `../qbui/libs/core/src/handlers.c3:114` still say `from cx.on_click` for non-click dismiss / `Kept` / dialog handlers instead of `cx.handler`.
  - `../qbui/docs/reference/app.md:100-103` passes redundant `, tmem` to `cx.choose_files(...)` immediately below prose stating `tmem` is the default.
- **Concrete fix**: Refresh these docstrings and the `app.md` example to match ADR-0042.

### 2.8 [Low] `libs/qbui/project.json` carries a stale version and macOS-only backend dependency

- **Where**: `../qbui/libs/qbui/project.json:2,5` (`"version": "0.5.0"` and `"dependencies": [ ..., "qbui_macos", ... ]`).
- **Actual behavior**: `libs/qbui/c3ro.json` properly scopes backends by `"platforms"`, while the checked-in `project.json` reflects a macOS generation from an earlier version (git tags are at `v0.7.2`).
- **Concrete fix**: Sync `"version"` on release or avoid committing platform-specific generated `project.json` dependency lists if c3ro regenerates them.

---

## 3. Missing pieces qbed will need next (publish, git dependency, CI, child processes, settings)

Per `docs/roadmap.md`, qbed's next milestone is publishing at `github.com/narusenia/qbed`, replacing `"path": "../qbui/libs/qbui"` with a git dependency, and enabling CI on macOS, Linux, and Windows.

### 3.1 [High] Tagged `v0.8.0` release of qbui + downstream CI & recipe-trust documentation

- **Why qbed needs it**: The latest tag on qbui is `v0.7.2`, which predates `Dock` documents & `on_change`, `Handle.watch`, `ScrollBarMode.AUTO_HIDE`, `look_of`, `kit::lsp`, core test helpers (`App.step`/`press`/`click`), and ADR-0042. qbed cannot switch `c3ro.json` from its local path dependency to a versioned git dependency until qbui cuts a release tag containing `554963b`+.
- **CI friction**: In non-interactive GitHub Actions, `c3ro` refuses to execute HarfBuzz's recipe (`libs/text/c3ro.json` -> `../../tools/recipes/harfbuzz.lua`) unless its hash is listed under `"recipes"` in the downstream app's `c3ro.json`. Downstream apps also need to know the Linux/Windows CI system dependencies (`xvfb`, `fontconfig`, `libvulkan1`, `libx11-6`, `dbus`, Vulkan/lavapipe) that qbui's own `.github/workflows/ci.yml` installs.
- **Concrete fix**: Tag `v0.8.0` on qbui `main`, smoke-test `c3ro add "github:narusenia/qbui@v0.8.0"` from an outside repo on all three OSes, and add a short "Using qbui in CI" recipe in `docs/reference/app.md` (covering `"recipes"` trust and Linux/Windows runner setup).

### 3.2 [High] Cross-platform path comparison and settings/theme serialization helpers

- **Why qbed needs it**: qbed had to write platform-conditional code (`$if env::DARWIN:` for `/private/var` / `/private/tmp` symlink prefixes and `$if env::DARWIN || env::WIN32:` for case folding in `src/lsp_session.c3:84-106`) to match `FileChange.path`, `lsp::uri_to_path`, and open tab paths reliably across macOS, Linux, and Windows — violating qbed's own "no platform code outside qbui" rule. qbed also wrote ~200 lines of JSON-to-`Theme` / hex-color parsing boilerplate (`src/settings.c3:122-155`, `512-667`).
- **Concrete fix**:
  1. Add a cross-platform path-canonicalization / equality helper (e.g. `qbui::same_path(a, b)` or `qbui::canonical_path(allocator, path)`) in `qbui_core` or `qbui_kit` so apps don't reimplement macOS `/private` and Windows slash/case rules.
  2. Add `qbui::parse_hex_color` / `qbui::format_hex_color` (and optionally a reflection-based `Theme` JSON helper using `$foreach $m : Theme::members:`, the same way `libs/core/src/theme.c3:128` already iterates `Theme` fields).

### 3.3 [High] Streaming child-process / LSP runner integration (with `cwd`, `env`, `stderr`, and non-blocking stop)

- **Why qbed needs it**: Today qbed spawns `ccu-lsp` via `kit::lsp`; next it will want build/test commands (`c3ro test`), formatters (`c3fmt`), and git status/diff in the Output panel. Right now:
  - `lsp::start` (`../qbui/libs/kit/src/lsp.c3:458-466`) does not accept `cwd` or `env` and discards `stderr`.
  - `LspClient.stop` (`lsp.c3:528-536`) polls `is_running()` with `thread::sleep_ms(10)` for up to 300 ms on the UI thread when restarting or closing.
  - There is no general streaming child-process helper alongside `Handle.spawn` / `Handle.watch`, so running a build tool and streaming stdout/stderr lines to an entity requires raw `std::os::process` + manual worker threads + `stop()` hooks.
- **Concrete fix**: Extend `lsp::start` with optional `cwd:`, `env:`, and stderr forwarding; avoid blocking the UI thread in `LspClient.stop` on folder switches; and consider a `Handle.watch`-style helper for streaming child-process output.

### 3.4 [Medium] Default font loading in `App.step` and consistent macOS deployment target for clean CI logs

- **Why qbed needs it**:
  - All six qbed headless test files (`test/qbed_test.c3:6-13`, `test/dock_test.c3:6-19`, `test/editor_ux_test.c3:6-13`, `test/settings_test.c3:6-26`, `test/syntax_test.c3:6-13`, `test/lsp_workspace_test.c3:6-13`) duplicate a 6-font `TEST_FONTS` loop because `App.step` (`../qbui/libs/core/src/testing.c3:17`) does not call `load_default_font(self)` the way `App.run` (`../qbui/libs/core/src/app.c3:337`) does. On minimal Linux CI runners, forgetting to install a matching font silently leaves text unmeasured.
  - On macOS, `c3ro test` / `c3ro build` prints ~60 `ld: warning: object file (...stb_image.o / libharfbuzz.a) was built for newer 'macOS' version (12.0) than being linked (11.0)` lines because C/CMake objects compile for macOS 12.0 while `c3c` defaults to linking 11.0.
- **Concrete fix**:
  1. Call `load_default_font(self)` lazily inside `App.step` when `!self.fonts.loaded` (or expose `App.load_default_font()`).
  2. Align the macOS deployment target in `tools/recipes/harfbuzz.lua` and `libs/text`'s C sources with `c3c`'s default (or document `"macos-min-version": "12.0"` in `docs/reference/README.md`).

### 3.5 [Low] Desktop window polish for packaged releases (`window_maximized`, saved geometry, window icon)

- **Why qbed needs it**: Once qbed is packaged as a standalone editor on Linux and Windows (where `Titlebar.NONE` draws custom window buttons):
  - `cx.toggle_maximized()` has no matching `cx.window_maximized()` query, so the maximize button cannot switch between Maximize and Restore icons.
  - There is no `cx.window_size()` / `WindowOptions.maximized` to persist window size and maximized state alongside `Dock.save`/`Dock.load`.
  - There is no `WindowOptions.icon` for Linux/Windows taskbar and title bar icons.
- **Concrete fix**: Add `cx.window_maximized()`, `cx.window_size()`, `WindowOptions.maximized`, and `WindowOptions.icon`.
