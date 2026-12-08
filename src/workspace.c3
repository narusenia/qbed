// Multi-tab workspace view: custom title bar, dockable panels (files, editor, problems, output), tab strip,
// code editors, menus, status bar, and unsaved-changes confirmation.
module qbed;
import qbui::kit::lsp, qbed::logging, qbed::syntax, qbui, qbui::kit, qbui::kit::headless, qbui::entity, rope, std::collections::list, std::io::file, std::io::path, std::os::env;

<* Height of the top tab strip and dock panel tab strips, in logical pixels. *>
const float TAB_BAR_HEIGHT = DOCK_TAB_HEIGHT;

<* What was waiting on the user's answer to the unsaved-changes dialog. *>
enum PendingAction {
	NONE,
	CLOSE_TAB, // close `pending_tab` after saving or discarding
	CLOSE_WINDOW, // close the window after saving or discarding every modified tab
}

<* Which quick-picker mode the workspace's CommandPalette is currently showing. *>
enum PaletteMode {
	NONE,
	COMMANDS, // Cmd/Ctrl+Shift+P: all workspace commands
	FILES, // Cmd/Ctrl+P: fuzzy search over workspace files
	SYMBOLS, // Cmd/Ctrl+R: document symbols in active file
	WORKSPACE_SYMBOLS, // Cmd/Ctrl+T: symbols across all workspace source files
	DEFINITIONS, // multi-location LSP Go to Definition picker
	CODE_ACTIONS, // Cmd/Ctrl+.: LSP Quick Fix / Code Actions picker
	RECENT, // File: Open Recent folders and files picker
}

<* One-based line and character column of a caret in the editor. *>
struct CaretPosition {
	sz line;
	sz column;
}

<* Heap-owned per-tab syntax and LSP state passed via `kit::Editor.hook_data`. *>
struct TabSyntax {
	entity::Handle{Workspace} workspace;
	Settings* settings;
	FindState* find;
	syntax::SyntaxEngine* engine;
	syntax::SyntaxTree tree;
	// shortcut: qbui gap kit::Editor.highlight does not pass Editor*, remove when qbui has it
	kit::Editor* editor;
	rope::Buffer* buffer;
	BracketCache brackets;
	List{lsp::Diagnostic} diagnostics; // owned diagnostics for gutter and text underlines
	List{syntax::DocumentSymbol} symbols; // cached document symbols for outline and breadcrumbs
	List{GitLineMark} git_marks; // per-line Git diff gutter indicators
	bool symbols_ready;
	ulong symbols_revision;
	syntax::Language symbols_language;
	bool lsp_opened; // true after textDocument/didOpen was sent to the active server
	long lsp_version; // monotonic LSP document version
	bool lsp_dirty; // buffer changed since last didChange
}

<* One open file (or untitled buffer) represented as a closable document tab in a workspace dock. *>
struct Tab {
	ulong id; // stable non-zero id for element keys and pending dialog targeting
	int dock_panel; // document panel index in `Workspace.dock`, or -1 before registration
	entity::Handle{kit::Editor} editor;
	String path; // heap path on disk; empty when untitled
	FileStamp disk_stamp; // last observed on-disk snapshot for external-change detection
	bool disk_conflict; // true when disk changed while the buffer had unsaved edits or was deleted
	TabSyntax* syntax; // heap-allocated so its address stays stable across `Workspace.tabs` resizes
}

<* Identifies a diagnostic row clicked in the Problems panel. *>
struct ProblemClick {
	ulong tab_id; // non-zero for an open tab, 0 for an unopened file in `LspState.diagnostic_uris`
	sz uri_index; // index into `LspState.diagnostic_uris` when `tab_id == 0`
	sz diag_index; // index into the target tab's or URI's diagnostic list
}

<*
 The main view of a qbed window: title bar, dockable panels (files, editor, problems, output), open tabs and status bar.
*>
struct Workspace {
	entity::Handle{Workspace} handle; // self handle passed to editor gutter markers
	List{Tab} tabs;
	sz active; // index of the active tab in `tabs`, or -1 when no tabs are open
	ulong next_tab_id;
	FontId font;
	String loaded_font_family; // heap copy of the last custom monospace family loaded live via `Cx.add_system_font` // monospace font used for newly opened editors
	bool wrap; // line wrap setting shared by editors in this workspace
	Settings* settings; // heap-allocated loaded themes and keymap so tab callbacks hold a stable pointer
	FindState* find_state; // heap-allocated search query shared with editor highlight callbacks
	syntax::SyntaxEngine* syntax; // heap-allocated so tab highlight callbacks hold a stable pointer
	entity::Handle{kit::MenuBar} bar;
	entity::Handle{kit::Dock} dock;
	SidebarMemory sidebar_memory; // remembers which left-sidebar panels were shown before Cmd/Ctrl+B hid them
	entity::Handle{kit::FileTree} tree;
	entity::Handle{kit::CommandPalette} palette;
	entity::Handle{kit::Toaster} toaster;
	entity::Handle{kit::TextField} find_input;
	entity::Handle{kit::TextField} replace_input;
	entity::Handle{kit::TextField} goto_input;
	bool find_open;
	bool replace_open;
	bool find_case_sensitive;
	bool find_whole_word;
	FindSummaryCache find_cache;
	bool goto_open;
	ProjectSearchState search;
	bool settings_open;
	usz settings_tab;
	entity::Handle{kit::TextField} settings_keymap_filter;
	Scroll settings_scroll;
	Scroll settings_keymap_scroll;
	bool watch_settings;
	WatchId settings_watch;
	bool watch_workspace;
	WatchId workspace_watch;
	WorkspaceFsState fs;
	PaletteMode palette_mode;
	List{CommandId} palette_commands; // parallels items shown in COMMANDS mode
	List{WorkspaceFile} palette_files; // parallels items shown in FILES mode
	List{syntax::DocumentSymbol} palette_symbols; // parallels items shown in SYMBOLS mode
	List{WorkspaceSymbol} palette_workspace_symbols; // parallels items shown in WORKSPACE_SYMBOLS mode
	List{lsp::Location} palette_definitions; // parallels items shown in DEFINITIONS mode
	List{lsp::CodeAction} palette_code_actions; // parallels items shown in CODE_ACTIONS mode
	List{RecentEntry} palette_recent; // parallels items shown in RECENT mode
	List{String} recent_folders; // MRU heap-owned folder paths persisted in session.json
	List{String} recent_files; // MRU heap-owned file paths persisted in session.json
	NavHistory nav; // back/forward cursor navigation history
	Scroll problems_scroll; // vertical scroll for the Problems panel
	Scroll output_scroll; // vertical scroll for the Output panel
	DString output; // workspace activity log text kept alongside `output_lines`
	List{String} output_lines; // bounded line list rendered by the virtualized Output panel
	GitTasksState tasks; // background task runner, Problems filter and Git branch state
	String root_dir; // heap path of the open workspace folder; empty when none
	String status; // heap transient message for the status bar; empty when none
	String startup_settings_warning; // heap warning summary queued at startup until first render can toast it
	bool status_error; // true when `status` describes a failure
	PendingAction pending; // non-NONE while the unsaved-changes dialog is showing
	ulong pending_tab; // id of the tab currently being confirmed
	bool follows_system_theme; // true until the user picks light or dark explicitly
	LspState lsp; // C3 language server session, cached diagnostics and popups
}

<*
 Create a workspace entity in `app`. When `root_dir` is given, the file tree loads that folder; when `path` or `text`
 is given (or no folder is open), an initial tab is opened holding `text` from `path`. `layout_json` restores a
 previously saved dock layout, falling back to `DEFAULT_LAYOUT` when empty or invalid. When `config_dir` is non-empty,
 `themes.json` and `keymap.json` are loaded from it, and `watch_settings` watches that folder for external changes.
*>
fn entity::Handle{Workspace} create_workspace(
	App* app,
	FontId font = 0,
	String path = "",
	String text = "",
	String root_dir = "",
	bool enable_lsp = true,
	String layout_json = "",
	String config_dir = "",
	bool watch_settings = false,
	bool watch_workspace = false,
	bool enable_git = false
) {
	kit::FileTree ft = kit::file_tree("");
	ft.look_of = &workspace_file_tree_look;
	ft.ignore_of = &workspace_file_tree_ignore;
	if (root_dir.len) (void)ft.load(root_dir);
	if (path.len) ft.set_active(path);

	kit::CommandPalette pal = kit::command_palette(app);
	pal.look_of = &workspace_palette_look;

	kit::TextField find_tf = kit::text_field(placeholder: "Find in file…", width: 220);
	find_tf.look_of = &inline_field_look;
	kit::TextField replace_tf = kit::text_field(placeholder: "Replace…", width: 220);
	replace_tf.look_of = &inline_field_look;
	kit::TextField goto_tf = kit::text_field(placeholder: "Line[:Column]", width: 160);
	goto_tf.look_of = &inline_field_look;
	kit::TextField search_tf = kit::text_field(placeholder: "Search across workspace…", width: 140);
	search_tf.look_of = &inline_field_look;
	kit::TextField search_filter_tf = kit::text_field(placeholder: "Files: src/, !test/", width: 120);
	search_filter_tf.look_of = &inline_field_look;
	kit::TextField search_replace_tf = kit::text_field(placeholder: "Replace in files…", width: 140);
	search_replace_tf.look_of = &inline_field_look;
	kit::TextField fs_tf = kit::text_field(placeholder: "path/to/file.c3", width: 180);
	fs_tf.look_of = &inline_field_look;
	kit::TextField km_filter_tf = kit::text_field(placeholder: "Filter key bindings…", width: 260);
	km_filter_tf.look_of = &inline_field_look;
	kit::TextField rename_tf = kit::text_field(placeholder: "New symbol name…", width: 200);
	rename_tf.look_of = &inline_field_look;

	kit::MenuBar menu = kit::menu_bar();
	menu.look_of = &workspace_menu_look;

	kit::Dock dock = make_dock_base();
	Workspace ws = {
		.active = -1,
		.next_tab_id = 1,
		.font = font,
		.wrap = true,
		.bar = entity::create(app, menu),
		.tree = entity::create(app, ft),
		.palette = entity::create(app, pal),
		.toaster = entity::create(app, kit::toaster()),
		.find_input = entity::create(app, find_tf),
		.replace_input = entity::create(app, replace_tf),
		.goto_input = entity::create(app, goto_tf),
		.search = {
			.input = entity::create(app, search_tf),
			.filter_input = entity::create(app, search_filter_tf),
			.replace_input = entity::create(app, search_replace_tf),
		},
		.settings_keymap_filter = entity::create(app, km_filter_tf),
		.watch_settings = watch_settings,
		.watch_workspace = watch_workspace,
		.fs = { .input = entity::create(app, fs_tf) },
		.follows_system_theme = true,
	};
	ws.tabs.init(mem);
	ws.sidebar_memory.init();
	ws.palette_commands.init(mem);
	ws.palette_files.init(mem);
	ws.palette_symbols.init(mem);
	ws.palette_workspace_symbols.init(mem);
	ws.palette_definitions.init(mem);
	ws.palette_code_actions.init(mem);
	ws.palette_recent.init(mem);
	ws.recent_folders.init(mem);
	ws.recent_files.init(mem);
	ws.nav.init();
	ws.tasks.init(enable_git);
	ws.search.matches.init(mem);
	ws.output.init(mem);
	ws.output_lines.init(mem);
	ws.lsp.init(enable_lsp);
	ws.lsp.rename_input = entity::create(app, rename_tf);
	ws.settings = alloc::new(mem, Settings);
	ws.settings.init(config_dir);
	ws.find_state = alloc::new(mem, FindState);
	*ws.find_state = { };
	ws.syntax = alloc::new(mem, syntax::SyntaxEngine);
	ws.syntax.init(mem);

	if (config_dir.len) {
		List{String} warnings;
		warnings.init(mem);
		defer {
			free_warnings(&warnings);
			warnings.free();
		}
		(void)ws.settings.reload(&warnings);
		ws.wrap = ws.settings.editor.wrap;
		report_settings_warnings(&ws, &warnings);
		if (warnings.len() && ws.status.len) replace_string(&ws.startup_settings_warning, ws.status);
	}

	if (root_dir.len) {
		replace_string(&ws.root_dir, root_dir);
		record_recent_path(&ws.recent_folders, root_dir);
	}
	if (path.len || text.len || !root_dir.len) {
		Tab initial = make_tab(&ws, app, path, text);
		open_tab_in_dock(&dock, &initial);
		ws.tabs.push(initial);
		ws.active = 0;
		if (path.len) record_recent_path(&ws.recent_files, path);
	}
	load_dock_layout(&dock, layout_json);
	ws.dock = entity::create(app, dock);
	entity::Handle{Workspace} h = entity::create(app, ws);
	Workspace* w = h.get(app)!!;
	w.handle = h;
	kit::FileTree* ft_ent = w.tree.get(app)!!;
	ft_ent.hook_data = w;
	ft_ent.decor_of = &workspace_file_tree_decor;
	foreach (&tab : w.tabs) tab.syntax.workspace = h;
	if (watch_settings && config_dir.len) {
		@pool() {
			if (!file::is_dir(config_dir)) {
				if (try dir = path::tnew(config_dir)) (void)path::mkdir(dir, recursive: true);
			}
		};
		w.settings_watch = h.watch(app, config_dir, &Workspace.settings_changed) ?? (WatchId)0;
	}
	if (watch_workspace && root_dir.len && file::is_dir(root_dir)) {
		w.workspace_watch = h.watch(app, root_dir, &Workspace.workspace_fs_changed, recursive: true) ?? (WatchId)0;
	}
	return h;
}

<* Free the workspace's owned strings, settings, syntax engine, LSP session, output log and tab list. *>
fn void Workspace.free(&self) {
	self.lsp.free();
	foreach (&tab : self.tabs) {
		if (tab.path.ptr) tab.path.free(mem);
		free_tab_syntax(tab.syntax);
	}
	self.tabs.free();
	if (self.syntax) {
		self.syntax.free();
		alloc::free(mem, self.syntax);
	}
	if (self.settings) {
		self.settings.free();
		alloc::free(mem, self.settings);
	}
	if (self.find_state) {
		self.find_state.free();
		alloc::free(mem, self.find_state);
	}
	self.find_cache.free();
	self.search.free();
	self.fs.free();
	self.sidebar_memory.free();
	self.palette_commands.free();
	free_workspace_files(&self.palette_files);
	self.palette_files.free();
	syntax::free_document_symbols(&self.palette_symbols, mem);
	self.palette_symbols.free();
	free_workspace_symbols(&self.palette_workspace_symbols, mem);
	self.palette_workspace_symbols.free();
	clear_palette_definitions(&self.palette_definitions);
	self.palette_definitions.free();
	clear_code_actions(&self.palette_code_actions);
	self.palette_code_actions.free();
	clear_recent_entries(&self.palette_recent);
	self.palette_recent.free();
	foreach (s : self.recent_folders) if (s.ptr) s.free(mem);
	self.recent_folders.free();
	foreach (s : self.recent_files) if (s.ptr) s.free(mem);
	self.recent_files.free();
	self.nav.free();
	self.output.free();
	foreach (s : self.output_lines) {
		if (s.ptr) s.free(mem);
	}
	self.output_lines.free();
	self.tasks.free();
	if (self.root_dir.ptr) self.root_dir.free(mem);
	if (self.loaded_font_family.ptr) self.loaded_font_family.free(mem);
	if (self.status.ptr) self.status.free(mem);
	if (self.startup_settings_warning.ptr) self.startup_settings_warning.free(mem);
}

<* The file name of `path`, or "untitled" when `path` is empty. *>
fn String file_name(String path) {
	if (!path.len) return "untitled";
	sz end = path.len;
	while (end > 1 && (path[end - 1] == '/' || path[end - 1] == '\\')) end--;
	String trimmed = path[:end];
	foreach_r (i, c : trimmed) {
		if (c == '/' || c == '\\') return i + 1 < trimmed.len ? trimmed[i + 1..] : trimmed;
	}
	return trimmed;
}

<* The parent directory of `path`, or empty when `path` has no directory separator. *>
fn String directory_of(String path) {
	foreach_r (i, c : path) {
		if (c == '/' || c == '\\') return i > 0 ? path[:i] : path[:1];
	}
	return "";
}

<* `path` relative to `root_dir` when inside it, else `path` itself (or "untitled" when empty). *>
fn String display_path(String path, String root_dir) {
	if (!path.len) return "untitled";
	if (root_dir.len && path.len > root_dir.len && path.starts_with(root_dir)) {
		char sep = path[root_dir.len];
		if (sep == '/' || sep == '\\') return path[root_dir.len + 1..];
	}
	return path;
}

<* Window title for `path` and optional workspace folder `root_dir`, allocated in `allocator`. *>
fn String window_title(String path, Allocator allocator, String root_dir = "") {
	if (!root_dir.len) return string::format(allocator, "%s — qbed", file_name(path));
	if (!path.len) return string::format(allocator, "%s — qbed", file_name(root_dir));
	return string::format(allocator, "%s — %s — qbed", file_name(path), file_name(root_dir));
}

<* Whether `data` appears to be binary (contains a NUL byte in its first 8 KiB). *>
fn bool is_binary_data(char[] data) {
	sz limit = data.len < 8192 ? data.len : 8192;
	for (sz i = 0; i < limit; i++) {
		if (data[i] == 0) return true;
	}
	return false;
}

<* One-based line and UTF-8 character column of `editor`'s primary caret. *>
fn CaretPosition caret_position(kit::Editor* editor) {
	rope::Rope* r = &editor.buffer.text;
	sz caret = editor.caret();
	sz line = r.line_of(caret);
	sz start = r.line_start(line);
	sz col = 1;
	for (sz i = start; i < caret; i++) {
		if ((r.byte_at(i) & 0xC0) != 0x80) col++;
	}
	return { line + 1, col };
}

<* The active tab, or null when no tabs are open. *>
fn Tab* Workspace.active_tab(&self) {
	if (self.active < 0 || self.active >= self.tabs.len()) return null;
	return &self.tabs[self.active];
}

<* The handle of the active tab's editor, or a zero handle when no tabs are open. *>
fn entity::Handle{kit::Editor} Workspace.active_editor(&self) {
	Tab* tab = self.active_tab();
	return tab ? tab.editor : (entity::Handle{kit::Editor}) { };
}

<* The path of the active tab, or empty when untitled or no tabs are open. *>
fn String Workspace.active_path(&self) {
	Tab* tab = self.active_tab();
	return tab ? tab.path : "";
}

<* Replace the status bar message with a heap copy of `message`. *>
fn void Workspace.set_status(&self, String message, bool is_error = false) {
	replace_string(&self.status, message);
	self.status_error = is_error;
}

<* Append one or more lines to the workspace's Output panel log. *>
fn void Workspace.append_output(&self, String line) {
	if (!line.len) return;
	self.output.append_string(line);
	if (line[^1] != '\n') self.output.append_char('\n');
	append_output_lines(self, line);
}

<* Open a new empty untitled tab and focus its editor. *>
fn void Workspace.new_file(&self, Cx* cx) {
	if (self.pending != NONE) return;
	Tab tab = make_tab(self, cx, "", "");
	self.dock.@change(cx ; d) {
		open_tab_in_dock(d, &tab);
	};
	self.tabs.push(tab);
	self.active = self.tabs.len() - 1;
	sync_tree_active(self, cx);
	self.set_status("");
	cx.focus(tab.editor);
}

<*
 Open `path` in a tab (switching to it if already open, or reusing a single untouched untitled tab).
 Returns false when reading fails or the file is binary.
*>
fn bool Workspace.open_file(&self, Cx* cx, String path) {
	if (self.pending != NONE) return false;
	@pool() {
		String target = normalized_path(path);
		sz existing = find_tab_by_path(self, target);
		if (existing >= 0) {
			self.active = existing;
			int panel = self.tabs[existing].dock_panel;
			self.dock.@change(cx ; kit::Dock* d) {
				if (panel >= 0) d.activate(panel);
			};
			sync_tree_active(self, cx);
			record_recent_path(&self.recent_files, target);
			self.set_status("");
			cx.focus(self.tabs[existing].editor);
			return true;
		}
		long max_bytes = (self.settings ? self.settings.editor.max_file_mb : DEFAULT_MAX_FILE_MB) << 20;
		if (try fsize = file::get_size(target)) {
			if (fsize > max_bytes) {
				logging::warn("refusing to open large file %s (%d bytes)", target, fsize);
				self.append_output(string::tformat("refused large file %s (%d bytes)", target, fsize));
				self.set_status(
					string::tformat(
						"File %s exceeds %d MiB limit",
						file_name(target),
						self.settings ? self.settings.editor.max_file_mb : DEFAULT_MAX_FILE_MB
					),
					is_error: true
				);
				self.toaster.show(
					cx,
					{
						.title = "File too large to open",
						.description = string::tformat("%s (limit %d MiB)", file_name(target), max_bytes >> 20),
						.kind = WARNING,
					}
				);
				return false;
			}
		}
		char[]? data = file::load_temp(target);
		if (catch err = data) {
			logging::error("cannot read %s: %s", target, err);
			self.append_output(string::tformat("cannot read %s: %s", target, err));
			self.set_status(string::tformat("Cannot read %s: %s", file_name(target), err), is_error: true);
			self.toaster.show(
				cx,
				{
					.title = "Cannot read file",
					.description = string::tformat("%s: %s", file_name(target), err),
					.kind = ERROR,
				}
			);
			return false;
		}
		if (is_binary_data(data)) {
			logging::warn("refusing to open binary file %s", target);
			self.append_output(string::tformat("refused binary file %s", target));
			self.set_status(string::tformat("Cannot open binary file %s", file_name(target)), is_error: true);
			self.toaster.show(
				cx,
				{ .title = "Cannot open binary file", .description = file_name(target), .kind = WARNING }
			);
			return false;
		}
		if (can_reuse_empty_tab(self, cx)) {
			Tab* tab = &self.tabs[0];
			tab.syntax.tree.set_language(syntax::language_for_path(target));
			tab.editor.@change(cx ; e) {
				e.set_text((String)data);
			};
			replace_string(&tab.path, target);
			tab.disk_stamp = probe_file_stamp(target);
			tab.disk_conflict = false;
			self.active = 0;
			self.dock.@change(cx ; d) {
				if (tab.dock_panel >= 0) {
					String name = file_name(target);
					d.rename(tab.dock_panel, name, tab_parent_hint(self, 0), id: target);
					d.panels[tab.dock_panel].icon = kit::file_icon(name);
					d.panels[tab.dock_panel].modified = false;
					d.activate(tab.dock_panel);
				} else {
					open_tab_in_dock(d, tab);
				}
			};
		} else {
			Tab tab = make_tab(self, cx, target, (String)data);
			self.dock.@change(cx ; d) {
				open_tab_in_dock(d, &tab);
			};
			self.tabs.push(tab);
			self.active = self.tabs.len() - 1;
		}
		lsp_tab_opened(self, cx, &self.tabs[self.active]);
		record_recent_path(&self.recent_files, target);
		sync_tree_active(self, cx);
		schedule_git_refresh(self, cx);
		self.set_status("");
		logging::info("opened %s", target);
		self.append_output(string::tformat("opened %s", target));
	};
	cx.focus(self.active_editor());
	return true;
}

<* Open the file most recently clicked in the workspace file tree. *>
fn void Workspace.open_tree_selection(&self, Cx* cx) {
	if (self.pending != NONE) return;
	@pool() {
		String selected = self.tree.get(cx)!!.selected_path.tcopy();
		if (selected.len) (void)self.open_file(cx, selected);
	};
}

<* Switch to the tab at `index` and focus its editor. *>
fn void Workspace.select_tab(&self, Cx* cx, usz index) {
	if (self.pending != NONE || index >= (usz)self.tabs.len()) return;
	self.active = (sz)index;
	int panel = self.tabs[self.active].dock_panel;
	self.dock.@change(cx ; kit::Dock* d) {
		if (panel >= 0) d.activate(panel);
	};
	sync_tree_active(self, cx);
	schedule_git_refresh(self, cx);
	cx.focus(self.tabs[self.active].editor);
}

<* Mark the tab whose editor received keyboard focus as active in the workspace and dock. *>
fn void Workspace.focus_tab(&self, Cx* cx, ulong tab_id) {
	if (self.pending != NONE) return cx.skip_render();
	sz idx = find_tab_by_id(self, tab_id);
	if (idx < 0) return cx.skip_render();
	int panel = self.tabs[idx].dock_panel;
	if (idx == self.active && self.dock.get(cx)!!.active == panel) return cx.skip_render();
	self.active = idx;
	self.dock.@change(cx ; kit::Dock* d) {
		if (panel >= 0) d.active = panel;
	};
	sync_tree_active(self, cx);
}

<* Handle `dock.on_change` when the user makes another document active in the dock. *>
fn void Workspace.dock_active_changed(&self, Cx* cx) {
	int panel = self.dock.get(cx)!!.active;
	sz idx = find_tab_by_dock_panel(self, panel);
	if (idx < 0 || idx == self.active) return cx.skip_render();
	self.active = idx;
	sync_tree_active(self, cx);
	schedule_git_refresh(self, cx);
	if (self.pending == NONE && !self.settings_open && !self.palette_open(cx)) {
		cx.focus(self.tabs[idx].editor);
	}
}

<* Handle `dock.on_close` when a document's close button or middle click asks to close it. *>
fn void Workspace.dock_close_document(&self, Cx* cx) {
	int panel = self.dock.get(cx)!!.closing;
	sz idx = find_tab_by_dock_panel(self, panel);
	if (idx < 0) return;
	self.request_close_tab(cx, (usz)idx);
}

<* Cycle to the next (`delta > 0`) or previous (`delta < 0`) open tab, wrapping around. *>
fn void Workspace.cycle_tab(&self, Cx* cx, sz delta) {
	if (self.pending != NONE || self.tabs.len() <= 1) return;
	sz count = self.tabs.len();
	sz cur = self.active >= 0 ? self.active : 0;
	sz next = ((cur + delta) % count + count) % count;
	self.select_tab(cx, (usz)next);
}

<* Write the active tab's text to `path` and mark it saved; false on error or when no tab is open. *>
fn bool Workspace.save_to(&self, Cx* cx, String path) {
	if (self.active < 0) return false;
	return save_tab_to(self, cx, self.active, path);
}

<* Save the active tab to its current path, or ask for one when `ask` is true or untitled; false if not written. *>
fn bool Workspace.write(&self, Cx* cx, bool ask) {
	if (self.active < 0) return false;
	return write_tab(self, cx, self.active, ask);
}

<* Open a folder in the workspace sidebar, loading its top-level entries into the file tree; false on error. *>
fn bool Workspace.open_folder(&self, Cx* cx, String dir) {
	if (self.pending != NONE || !dir.len) return false;
	bool ok = false;
	@pool() {
		String target = normalized_path(dir);
		self.tree.@change(cx ; kit::FileTree* ft) {
			ok = ft.load(target);
			if (ok) ft.set_active(self.active_path());
		};
		if (!ok) {
			self.set_status(string::tformat("Cannot open folder %s", file_name(target)), is_error: true);
			self.toaster.show(cx, { .title = "Cannot open folder", .description = file_name(target), .kind = ERROR });
			return false;
		}
		replace_string(&self.root_dir, target);
		record_recent_path(&self.recent_folders, target);
		sync_workspace_watch(self, cx);
		schedule_git_refresh(self, cx);
		lsp_restart_for_root(self, cx);
		self.dock.@change(cx ; kit::Dock* d) {
			dock_show_panel(d, PANEL_FILES);
		};
		self.set_status("");
		logging::info("opened folder %s", target);
		self.append_output(string::tformat("opened folder %s", target));
	};
	return true;
}

<* Choose a workspace folder from the system folder picker and open it in the sidebar. *>
fn void Workspace.choose_folder(&self, Cx* cx) {
	if (self.pending != NONE) return;
	@pool() {
		String[] paths = cx.choose_files({ .kind = FOLDER, .title = "Open Folder", .directory = self.root_dir });
		if (paths.len) (void)self.open_folder(cx, paths[0]);
	};
}

<* Open one or more files from the system file dialog into tabs. *>
fn void Workspace.open(&self, Cx* cx) {
	if (self.pending != NONE) return;
	@pool() {
		String dir = directory_of(self.active_path());
		if (!dir.len) dir = self.root_dir;
		String[] paths = cx.choose_files({ .title = "Open", .directory = dir, .multiple = true });
		foreach (p : paths) (void)self.open_file(cx, p);
	};
}

<* Save the active tab, prompting for a path when untitled. *>
fn void Workspace.save(&self, Cx* cx) {
	if (self.pending != NONE) return;
	(void)self.write(cx, false);
}

<* Save the active tab under a path chosen from the save dialog. *>
fn void Workspace.save_as(&self, Cx* cx) {
	if (self.pending != NONE) return;
	(void)self.write(cx, true);
}

<* Close the tab at `index`, asking first if it has unsaved changes. *>
fn void Workspace.request_close_tab(&self, Cx* cx, usz index) {
	if (self.pending != NONE || index >= (usz)self.tabs.len()) return;
	sz idx = (sz)index;
	if (self.tabs[idx].editor.get(cx)!!.modified()) {
		self.active = idx;
		int panel = self.tabs[idx].dock_panel;
		self.dock.@change(cx ; kit::Dock* d) {
			if (panel >= 0) d.activate(panel);
		};
		sync_tree_active(self, cx);
		self.pending = CLOSE_TAB;
		self.pending_tab = self.tabs[idx].id;
		return;
	}
	remove_tab(self, cx, idx);
}

<* Close the active tab (or the window when no tabs are open), asking first if unsaved. *>
fn void Workspace.close_active_tab(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.active >= 0) {
		self.request_close_tab(cx, (usz)self.active);
		return;
	}
	cx.request_close();
}

<* Close the window, or ask first if any open tab has unsaved changes. *>
fn void Workspace.request_close(&self, Cx* cx) {
	if (self.palette_open(cx)) close_palette(self, cx);
	self.settings_open = false;
	sz dirty = first_modified_tab(self, cx);
	if (dirty >= 0) {
		self.active = dirty;
		int panel = self.tabs[dirty].dock_panel;
		self.dock.@change(cx ; kit::Dock* d) {
			if (panel >= 0) d.activate(panel);
		};
		sync_tree_active(self, cx);
		self.pending = CLOSE_WINDOW;
		self.pending_tab = self.tabs[dirty].id;
		return;
	}
	cx.close_window();
}

<* Save the confirmed tab and continue the pending tab or window close. *>
fn void Workspace.confirm_save(&self, Cx* cx) {
	sz idx = find_tab_by_id(self, self.pending_tab);
	if (idx >= 0 && !write_tab(self, cx, idx, false)) return;
	PendingAction action = self.pending;
	if (action == CLOSE_TAB) {
		self.pending = NONE;
		self.pending_tab = 0;
		if (idx >= 0) remove_tab(self, cx, idx);
		return;
	}
	advance_window_close(self, cx);
}

<* Discard changes in the confirmed tab and continue the pending tab or window close. *>
fn void Workspace.confirm_discard(&self, Cx* cx) {
	sz idx = find_tab_by_id(self, self.pending_tab);
	PendingAction action = self.pending;
	if (idx >= 0) remove_tab(self, cx, idx);
	if (action == CLOSE_TAB) {
		self.pending = NONE;
		self.pending_tab = 0;
		return;
	}
	advance_window_close(self, cx);
}

<* Dismiss the unsaved-changes dialog and return focus to the active editor. *>
fn void Workspace.cancel_pending(&self, Cx* cx) {
	self.pending = NONE;
	self.pending_tab = 0;
	if (self.active >= 0) cx.focus(self.tabs[self.active].editor);
}

<* Forward an editor editing action from a menu item to the active code editor. *>
fn void Workspace.edit(&self, Cx* cx, kit::TextAction action) {
	if (self.pending != NONE || self.active < 0) return;
	self.tabs[self.active].editor.@change(cx ; kit::Editor* e) {
		e.act(cx, action);
	};
}

<* Whether the workspace's command palette or file search modal is currently open. *>
fn bool Workspace.palette_open(&self, Cx* cx) => self.palette.get(cx)!!.open;

<* Toggle the entire left sidebar (all panels on the left side of the dock), remembering what was shown. *>
fn void Workspace.toggle_sidebar(&self, Cx* cx) {
	if (self.pending != NONE) return;
	self.dock.@change(cx ; kit::Dock* d) {
		dock_toggle_left_sidebar(d, &self.sidebar_memory);
	};
}

<* Toggle the Problems panel's visibility in the dock. *>
fn void Workspace.toggle_problems(&self, Cx* cx) {
	if (self.pending != NONE) return;
	self.dock.@change(cx ; kit::Dock* d) {
		dock_toggle_panel(d, PANEL_PROBLEMS);
	};
}

<* Toggle the Output panel's visibility in the dock. *>
fn void Workspace.toggle_output(&self, Cx* cx) {
	if (self.pending != NONE) return;
	self.dock.@change(cx ; kit::Dock* d) {
		dock_toggle_panel(d, PANEL_OUTPUT);
	};
}

<* Show the Output dock panel (used by error toast action buttons). *>
fn void Workspace.show_output(&self, Cx* cx) {
	if (self.pending != NONE) return;
	self.dock.@change(cx ; kit::Dock* d) {
		dock_show_panel(d, PANEL_OUTPUT);
	};
}

<* Reset the workspace dock back to `DEFAULT_LAYOUT`. *>
fn void Workspace.reset_layout(&self, Cx* cx) {
	if (self.pending != NONE) return;
	self.sidebar_memory.clear();
	self.dock.@change(cx ; kit::Dock* d) {
		d.load(DEFAULT_LAYOUT)!!;
		d.pinned_size = { };
	};
}

<* Open and focus the diagnostic clicked in the Problems panel. *>
fn void Workspace.open_problem(&self, Cx* cx, ProblemClick click) {
	if (self.pending != NONE) return;
	record_nav_point(self, cx);
	if (click.tab_id != 0) {
		sz idx = find_tab_by_id(self, click.tab_id);
		if (idx < 0 || !self.tabs[idx].syntax) return;
		Tab* tab = &self.tabs[idx];
		if (click.diag_index < 0 || click.diag_index >= tab.syntax.diagnostics.len()) return;
		self.active = idx;
		int panel = tab.dock_panel;
		self.dock.@change(cx ; kit::Dock* d) {
			if (panel >= 0) d.activate(panel);
		};
		sync_tree_active(self, cx);
		lsp::Diagnostic* d = &tab.syntax.diagnostics[click.diag_index];
		jump_tab_to_position(self, cx, tab, d.range.start);
		self.set_status(d.message, is_error: d.severity == ERROR);
		return;
	}
	if (click.uri_index < 0 || click.uri_index >= self.lsp.diagnostic_uris.len()) return;
	@pool() {
		String uri = self.lsp.diagnostic_uris[click.uri_index];
		List{lsp::Diagnostic}? list = self.lsp.diagnostics.get(uri);
		if (catch list) return;
		if (click.diag_index < 0 || click.diag_index >= list.len()) return;
		lsp::Diagnostic* d = &list[click.diag_index];
		lsp::Position pos = d.range.start;
		lsp::DiagnosticSeverity sev = d.severity;
		String msg = d.message.tcopy();
		String fs_path = lsp::uri_to_path(tmem, uri);
		if (!fs_path.len || !self.open_file(cx, fs_path)) return;
		Tab* active = self.active_tab();
		if (active) jump_tab_to_position(self, cx, active, pos);
		self.set_status(msg, is_error: sev == ERROR);
	};
}

<* Open the command palette listing every workspace command with its shortcut, or close it if already showing. *>
fn void Workspace.open_command_palette(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.palette_open(cx) && self.palette_mode == COMMANDS) {
		close_palette(self, cx);
		restore_editor_focus(self, cx);
		return;
	}
	self.palette_commands.clear();
	@pool() {
		kit::PaletteItem[] items = mem::temp_array(kit::PaletteItem, WORKSPACE_COMMANDS.len);
		bool has_tab = self.active >= 0;
		foreach (i, spec : WORKSPACE_COMMANDS) {
			self.palette_commands.push(spec.id);
			items[i] = {
				.label = spec.palette_label,
				.shortcut = self.settings.command_keys(spec.id),
				.disabled = spec.needs_tab && !has_tab,
				.icon = command_icon(spec.id),
			};
		}
		self.palette_mode = COMMANDS;
		self.palette.@change(cx ; kit::CommandPalette* pal) {
			pal.open_items(cx, items, placeholder: "Run a command…", empty_message: "No matching commands");
		};
	};
}

<* Open fuzzy file search over the workspace root folder (or open files when no folder is open), or toggle closed. *>
fn void Workspace.open_file_search(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.palette_open(cx) && self.palette_mode == FILES) {
		close_palette(self, cx);
		restore_editor_focus(self, cx);
		return;
	}
	if (self.root_dir.len) {
		collect_workspace_files(self.root_dir, &self.palette_files);
		// Bubble currently open tabs to the top of Quick Open while keeping non-open files sorted below.
		sz insert_at = 0;
		for (sz i = 0; i < self.palette_files.len(); i++) {
			bool is_open = false;
			foreach (&tab : self.tabs) {
				if (tab.path.len && tab.path == self.palette_files[i].full_path) {
					is_open = true;
					break;
				}
			}
			if (is_open) {
				if (i != insert_at) {
					WorkspaceFile moved = self.palette_files[i];
					for (sz k = i; k > insert_at; k--) self.palette_files[k] = self.palette_files[k - 1];
					self.palette_files[insert_at] = moved;
				}
				insert_at++;
			}
		}
	} else {
		free_workspace_files(&self.palette_files);
		foreach (&tab : self.tabs) {
			if (!tab.path.len) continue;
			self.palette_files.push({ .full_path = tab.path.copy(mem), .rel_path = file_name(tab.path).copy(mem) });
		}
	}
	@pool() {
		kit::PaletteItem[] items = mem::temp_array(kit::PaletteItem, self.palette_files.len());
		foreach (i, &f : self.palette_files) {
			bool is_open = false;
			foreach (&tab : self.tabs) {
				if (tab.path.len && tab.path == f.full_path) {
					is_open = true;
					break;
				}
			}
			items[i] = {
				.label = f.rel_path,
				.detail = is_open ? "Open" : "",
				.icon = kit::file_icon(f.rel_path),
			};
		}
		self.palette_mode = FILES;
		String empty = self.root_dir.len ? "No matching files"
			: "No folder open — use Open Folder… to search files";
		self.palette.@change(cx ; kit::CommandPalette* pal) {
			pal.open_items(cx, items, placeholder: "Open file by name…", empty_message: empty);
		};
	};
}

<* Execute the command or open the file confirmed in the workspace palette. *>
fn void Workspace.palette_confirmed(&self, Cx* cx) {
	sz chosen = self.palette.get(cx)!!.chosen;
	PaletteMode mode = self.palette_mode;
	self.palette_mode = NONE;
	if (chosen < 0) return;
	if (mode == COMMANDS && chosen < self.palette_commands.len()) {
		CommandId id = self.palette_commands[chosen];
		self.run_command(cx, id);
		if (self.pending == NONE && !self.palette_open(cx)) restore_editor_focus(self, cx);
		return;
	}
	if (mode == FILES && chosen < self.palette_files.len()) {
		@pool() {
			String target = self.palette_files[chosen].full_path.tcopy();
			(void)self.open_file(cx, target);
		};
		return;
	}
	if (mode == SYMBOLS && chosen < self.palette_symbols.len()) {
		Tab* tab = self.active_tab();
		if (tab) {
			record_nav_point(self, cx);
			sz off = self.palette_symbols[chosen].start_byte;
			tab.editor.@change(cx ; kit::Editor* ed) {
				sz clamped = off <= ed.buffer.text.len() ? off : ed.buffer.text.len();
				ed.select(clamped, clamped);
			};
			cx.focus(tab.editor);
		}
		return;
	}
	if (mode == WORKSPACE_SYMBOLS && chosen < self.palette_workspace_symbols.len()) {
		WorkspaceSymbol sym = self.palette_workspace_symbols[chosen];
		@pool() {
			String target_path = sym.full_path.tcopy();
			sz target_off = sym.start_byte;
			record_nav_point(self, cx);
			if (self.open_file(cx, target_path)) {
				Tab* active = self.active_tab();
				if (active) {
					active.editor.@change(cx ; kit::Editor* ed) {
						sz clamped = target_off <= ed.buffer.text.len() ? target_off : ed.buffer.text.len();
						ed.select(clamped, clamped);
						ed.reveal_caret();
					};
					cx.focus(active.editor);
				}
			}
		};
		return;
	}
	if (mode == DEFINITIONS && chosen < self.palette_definitions.len()) {
		lsp::Location loc = self.palette_definitions[chosen];
		@pool() {
			String target_path = lsp::uri_to_path(tmem, loc.uri);
			if (target_path.len) {
				record_nav_point(self, cx);
				if (self.open_file(cx, target_path)) {
					Tab* active = self.active_tab();
					if (active) jump_tab_to_position(self, cx, active, loc.range.start);
				}
			}
		};
		return;
	}
	if (mode == CODE_ACTIONS && chosen < self.palette_code_actions.len()) {
		self.apply_chosen_code_action(cx, chosen);
		return;
	}
	if (mode == RECENT && chosen < self.palette_recent.len()) {
		RecentEntry entry = self.palette_recent[chosen];
		@pool() {
			String target = entry.path.tcopy();
			if (entry.is_dir) {
				(void)self.open_folder(cx, target);
			} else {
				(void)self.open_file(cx, target);
			}
		};
	}
}

<* Clear palette state and return focus to the active editor when the palette is dismissed. *>
fn void Workspace.palette_dismissed(&self, Cx* cx) {
	self.palette_mode = NONE;
	restore_editor_focus(self, cx);
}

<* Dispatch a workspace command from either the menu bar or the command palette. *>
fn void Workspace.run_command(&self, Cx* cx, CommandId id) {
	switch (id) {
		case NEW_FILE: self.new_file(cx);
		case NEW_FILE_IN_FOLDER: self.start_fs_prompt(cx, FsPromptMode.NEW_FILE);
		case NEW_FOLDER: self.start_fs_prompt(cx, FsPromptMode.NEW_FOLDER);
		case RENAME_FILE: self.start_fs_prompt(cx, FsPromptMode.RENAME_FILE);
		case DELETE_FILE: self.start_fs_prompt(cx, FsPromptMode.CONFIRM_DELETE);
		case REFRESH_FILES: self.refresh_files(cx);
		case RELOAD_FILE: self.reload_active_file(cx);
		case OPEN_FILE: self.open(cx);
		case OPEN_FOLDER: self.choose_folder(cx);
		case OPEN_RECENT: self.open_recent_picker(cx);
		case QUICK_OPEN_FILE: self.open_file_search(cx);
		case SAVE: self.save(cx);
		case SAVE_AS: self.save_as(cx);
		case SAVE_ALL: self.save_all(cx);
		case CLOSE_TAB: self.close_active_tab(cx);
		case CLOSE_OTHER_TABS: self.close_other_tabs(cx);
		case CLOSE_ALL_TABS: self.close_all_tabs(cx);
		case COPY_RELATIVE_PATH: self.copy_relative_path(cx);
		case CLOSE_WINDOW: cx.request_close();
		case UNDO: self.edit(cx, kit::TextAction.UNDO);
		case REDO: self.edit(cx, kit::TextAction.REDO);
		case CUT: self.edit(cx, kit::TextAction.CUT);
		case COPY: self.edit(cx, kit::TextAction.COPY);
		case PASTE: self.edit(cx, kit::TextAction.PASTE);
		case SELECT_ALL: self.edit(cx, kit::TextAction.SELECT_ALL);
		case TOGGLE_COMMENT: self.toggle_comment(cx);
		case MOVE_LINE_UP: self.move_lines(cx, -1);
		case MOVE_LINE_DOWN: self.move_lines(cx, 1);
		case DUPLICATE_LINE: self.duplicate_line(cx);
		case INSERT_LINE_BELOW: self.insert_line_below(cx);
		case INSERT_LINE_ABOVE: self.insert_line_above(cx);
		case DELETE_LINE: self.delete_lines(cx);
		case JOIN_LINES: self.join_lines(cx);
		case SORT_LINES_ASC: self.sort_lines(cx, descending: false);
		case SORT_LINES_DESC: self.sort_lines(cx, descending: true);
		case TRANSFORM_UPPERCASE: self.transform_case(cx, uppercase: true);
		case TRANSFORM_LOWERCASE: self.transform_case(cx, uppercase: false);
		case TOGGLE_LINE_ENDINGS: self.toggle_line_endings(cx);
		case SELECT_NEXT_OCCURRENCE: self.select_next_occurrence(cx);
		case INDENT_LINES: self.indent_lines(cx, outdent: false);
		case OUTDENT_LINES: self.indent_lines(cx, outdent: true);
		case TRIM_TRAILING_WHITESPACE: self.trim_trailing_whitespace(cx);
		case FIND: self.open_find(cx);
		case REPLACE: self.open_replace(cx);
		case FIND_NEXT: self.find_next(cx);
		case FIND_PREV: self.find_prev(cx);
		case PROJECT_SEARCH: self.open_project_search(cx);
		case GO_TO_LINE: self.open_go_to_line(cx);
		case GO_TO_SYMBOL: self.open_symbol_picker(cx);
		case GO_TO_WORKSPACE_SYMBOL: self.open_workspace_symbol_picker(cx);
		case JUMP_TO_MATCHING_BRACKET: self.jump_to_matching_bracket(cx);
		case NAVIGATE_BACK: self.navigate_back(cx);
		case NAVIGATE_FORWARD: self.navigate_forward(cx);
		case TRIGGER_COMPLETION: self.trigger_completion(cx);
		case GO_TO_DEFINITION: self.go_to_definition(cx);
		case FIND_REFERENCES: self.find_references(cx);
		case RENAME_SYMBOL: self.open_rename_symbol(cx);
		case CODE_ACTIONS: self.request_code_actions(cx);
		case SIGNATURE_HELP: self.show_signature_help(cx);
		case SHOW_HOVER: self.show_hover(cx);
		case NEXT_DIAGNOSTIC: self.next_diagnostic(cx);
		case FORMAT_DOCUMENT: self.format_document(cx);
		case RUN_TESTS: self.run_tests(cx);
		case RUN_BUILD: self.run_build(cx);
		case RESTART_LSP: self.restart_lsp(cx);
		case COMMAND_PALETTE: self.open_command_palette(cx);
		case NEXT_TAB: self.cycle_tab(cx, 1);
		case PREV_TAB: self.cycle_tab(cx, -1);
		case TOGGLE_SIDEBAR: self.toggle_sidebar(cx);
		case TOGGLE_SEARCH: self.toggle_search(cx);
		case TOGGLE_PROBLEMS: self.toggle_problems(cx);
		case TOGGLE_OUTPUT: self.toggle_output(cx);
		case CLEAR_OUTPUT: self.clear_output(cx);
		case RESET_LAYOUT: self.reset_layout(cx);
		case TOGGLE_WRAP: self.toggle_wrap(cx);
		case TOGGLE_WHITESPACE: self.cycle_whitespace(cx);
		case TOGGLE_INDENT_GUIDES: self.toggle_indent_guides(cx);
		case ZOOM_IN: self.zoom_editor(cx, 1f);
		case ZOOM_OUT: self.zoom_editor(cx, -1f);
		case ZOOM_RESET: self.reset_zoom(cx);
		case DARK_THEME: self.use_dark_theme(cx);
		case LIGHT_THEME: self.use_light_theme(cx);
		case FOLLOW_SYSTEM_THEME: self.follow_system_theme(cx);
		case OPEN_SETTINGS: self.open_settings(cx);
		case OPEN_SETTINGS_FILE: self.open_settings_file(cx, SETTINGS_FILE_NAME);
		case OPEN_THEMES: self.open_settings_file(cx, THEMES_FILE_NAME);
		case OPEN_KEYMAP: self.open_settings_file(cx, KEYMAP_FILE_NAME);
		case RELOAD_SETTINGS: self.reload_settings(cx, from_watcher: false);
	}
}

<* Toggle line wrapping across open editors and for newly opened tabs. *>
fn void Workspace.toggle_wrap(&self, Cx* cx) {
	self.wrap = !self.wrap;
	if (self.settings) self.settings.editor.wrap = self.wrap;
	foreach (&tab : self.tabs) {
		tab.editor.@change(cx ; kit::Editor* e) {
			e.wrap = self.wrap;
		};
	}
}

<* Switch to qbed's dark theme (loaded from `themes.json` or the built-in default). *>
fn void Workspace.use_dark_theme(&self, Cx* cx) {
	self.follows_system_theme = false;
	cx.set_theme(self.settings.dark_theme);
}

<* Switch to qbed's light theme (loaded from `themes.json` or the built-in default). *>
fn void Workspace.use_light_theme(&self, Cx* cx) {
	self.follows_system_theme = false;
	cx.set_theme(self.settings.light_theme);
}

<* Toggle between qbed's dark and light themes. *>
fn void Workspace.toggle_theme(&self, Cx* cx) {
	self.follows_system_theme = false;
	cx.set_theme(cx.theme().dark ? self.settings.light_theme : self.settings.dark_theme);
}

<* Follow the operating system's light or dark appearance with qbed's themes. *>
fn void Workspace.follow_system_theme(&self, Cx* cx) {
	self.follows_system_theme = true;
	cx.follow_system_theme(self.settings.light_theme, self.settings.dark_theme);
}

<* Reload settings when the config-folder watch reports an external change to `themes.json` or `keymap.json`. *>
fn void Workspace.settings_changed(&self, Cx* cx, FileChange change) {
	if (!self.settings || !is_watched_settings_change(change)) return cx.skip_render();
	if (!self.settings.has_disk_changes()) return cx.skip_render();
	self.reload_settings(cx, from_watcher: true);
}

<*
 Reload `themes.json` and `keymap.json` from disk, applying updated themes, syntax palettes and keymaps live across the
 workspace and reporting any errors without crashing.
*>
fn void Workspace.reload_settings(&self, Cx* cx, bool from_watcher = false) {
	if (!self.settings) return;
	List{String} warnings;
	warnings.init(mem);
	defer {
		free_warnings(&warnings);
		warnings.free();
	}

	bool ok = self.settings.reload(&warnings);
	self.wrap = self.settings.editor.wrap;
	if (self.settings.editor.font_family.len && self.settings.editor.font_family != self.loaded_font_family) {
		if (try added = cx.add_system_font(self.settings.editor.font_family)) {
			self.font = added;
			replace_string(&self.loaded_font_family, self.settings.editor.font_family);
		}
	}
	if (self.font) cx.set_tab_stop(self.font, (float)self.settings.editor.tab_width);
	apply_loaded_themes(self, cx);
	foreach (&tab : self.tabs) {
		tab.editor.@change(cx ; kit::Editor* ed) {
			ed.font = self.font;
			self.settings.apply_to_editor(ed);
		};
	}
	if (!ok) {
		report_settings_warnings(self, &warnings);
		self.toaster.show(
			cx,
			{
				.title = "Settings error",
				.description = self.status,
				.kind = ERROR,
				.duration = kit::TOAST_FOREVER,
				.action = "Output",
				.on_action = cx.handler(&Workspace.show_output),
			}
		);
		return;
	}
	String msg = from_watcher ? "Reloaded settings" : "Settings reloaded";
	self.set_status(msg);
	self.toaster.show(
		cx,
		{
			.title = msg,
			.description = "Themes and keymap updated",
			.kind = SUCCESS,
			.duration = qbui::ms(2500),
		}
	);
	logging::info("reloaded settings from %s", self.settings.config_dir);
	self.append_output("reloaded settings");
}

<* Open `file_name` (`themes.json` or `keymap.json`) inside the config folder, creating it with defaults if missing. *>
fn void Workspace.open_settings_file(&self, Cx* cx, String file_name) {
	if (self.pending != NONE) return;
	@pool() {
		String dir = self.settings.config_dir;
		if (!dir.len) {
			String? default_dir = config_dir_path(tmem);
			if (catch err = default_dir) {
				self.set_status(string::tformat("Cannot locate config folder: %s", err), is_error: true);
				self.toaster.show(
					cx,
					{
						.title = "Cannot locate config folder",
						.description = string::tformat("%s", err),
						.kind = ERROR,
					}
				);
				return;
			}
			dir = default_dir;
		}
		String defaults;
		if (file_name == SETTINGS_FILE_NAME) {
			defaults = format_default_settings_json(tmem, &self.settings.editor);
		} else if (file_name == THEMES_FILE_NAME) {
			defaults = format_default_themes_json(tmem, self.settings.theme_preset);
		} else {
			defaults = format_default_keymap_json(tmem);
		}
		String? target = ensure_settings_file(tmem, dir, file_name, defaults);
		if (catch err = target) {
			logging::error("cannot create %s: %s", file_name, err);
			self.set_status(string::tformat("Cannot create %s: %s", file_name, err), is_error: true);
			self.toaster.show(
				cx,
				{
					.title = "Cannot create settings file",
					.description = string::tformat("%s: %s", file_name, err),
					.kind = ERROR,
				}
			);
			return;
		}
		(void)self.open_file(cx, target);
	};
}

<* Handle configured editor-pane command chords (such as Go to Definition and Next Diagnostic). *>
fn void Workspace.editor_pane_key(&self, Cx* cx, KeyEvent event) {
	if (self.pending != NONE || self.palette_open(cx) || !event.down) {
		cx.propagate();
		cx.skip_render();
		return;
	}
	if (event.key == ESCAPE && !event.mods.ctrl && !event.mods.alt && !event.mods.cmd && !event.mods.shift) {
		// shortcut: qbui gap kit::Editor consumes Escape even with a single collapsed caret, remove when qbui has it
		Tab* tab = self.active_tab();
		if (tab) {
			kit::Editor* ed = tab.editor.get(cx)!!;
			kit::Selection sel = ed.selection();
			if (ed.selections.len() > 1 || sel.anchor != sel.caret || ed.hover_text.len > 0) {
				tab.editor.@change(cx ; kit::Editor* e) {
					e.act(cx, SINGLE_CARET);
				};
				return;
			}
		}
		if (self.lsp.signature_open) {
			self.dismiss_signature_help(cx);
			return;
		}
		if (self.find_open || self.goto_open || self.lsp.rename_open) {
			self.close_inline_bar(cx);
			return;
		}
	}
	if (matches_command_chord(self.settings, GO_TO_DEFINITION, event)) {
		self.go_to_definition(cx);
		return;
	}
	if (matches_command_chord(self.settings, NEXT_DIAGNOSTIC, event)) {
		self.next_diagnostic(cx);
		return;
	}
	if (matches_command_chord(self.settings, RENAME_SYMBOL, event)) {
		self.open_rename_symbol(cx);
		return;
	}
	if (matches_command_chord(self.settings, CODE_ACTIONS, event)) {
		self.request_code_actions(cx);
		return;
	}
	if (matches_command_chord(self.settings, SIGNATURE_HELP, event)) {
		self.show_signature_help(cx);
		return;
	}
	cx.propagate();
	cx.skip_render();
}

<* React to user edits in a tab's editor: clear transient status and notify the LSP session. *>
fn void Workspace.editor_changed(&self, Cx* cx, ulong tab_id) {
	sz idx = find_tab_by_id(self, tab_id);
	Tab* tab = idx >= 0 ? &self.tabs[idx] : self.active_tab();
	bool had_status = self.status.len > 0;
	if (had_status) self.set_status("");
	if (tab) lsp_on_editor_changed(self, cx, tab);
	if (!had_status) cx.skip_render();
}

<* Activate the right-clicked split editor tab and open the editor context menu at the pointer. *>
fn void Workspace.context_menu_for_tab(&self, Cx* cx, ulong tab_id) {
	sz idx = find_tab_by_id(self, tab_id);
	if (idx >= 0 && idx != self.active) {
		self.active = idx;
		int panel = self.tabs[idx].dock_panel;
		self.dock.@change(cx ; kit::Dock* d) {
			if (panel >= 0) d.active = panel;
		};
		sync_tree_active(self, cx);
	}
	self.context_menu(cx);
}

<* Open the editor context menu at the pointer, showing configured shortcuts from the active keymap. *>
fn void Workspace.context_menu(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* active = self.active_tab();
	Settings* s = self.settings;
	if (active && is_lsp_tab(active)) {
		cx.show_menu(
			{
				{
					.label = "Go to Definition",
					.keys = s.command_keys(GO_TO_DEFINITION),
					.on = cx.handler(&Workspace.go_to_definition),
					.icon = qbui::icon(Lucide.EXTERNAL_LINK),
				},
				{
					.label = "Find References",
					.keys = s.command_keys(FIND_REFERENCES),
					.on = cx.handler(&Workspace.find_references),
					.icon = qbui::icon(Lucide.SEARCH),
				},
				{
					.label = "Rename Symbol…",
					.keys = s.command_keys(RENAME_SYMBOL),
					.on = cx.handler(&Workspace.open_rename_symbol),
					.icon = qbui::icon(Lucide.PENCIL),
				},
				{
					.label = "Quick Fix / Code Actions…",
					.keys = s.command_keys(CODE_ACTIONS),
					.on = cx.handler(&Workspace.request_code_actions),
					.icon = qbui::icon(Lucide.CIRCLE_CHECK),
				},
				{
					.label = "Show Hover",
					.keys = s.command_keys(SHOW_HOVER),
					.on = cx.handler(&Workspace.show_hover),
					.icon = qbui::icon(Lucide.INFO),
				},
				{
					.label = "Trigger Completion",
					.keys = s.command_keys(TRIGGER_COMPLETION),
					.on = cx.handler(&Workspace.trigger_completion),
					.icon = qbui::icon(Lucide.LIST),
				},
				{ },
				{
					.label = "Find…",
					.keys = s.command_keys(FIND),
					.on = cx.handler(&Workspace.open_find),
					.icon = qbui::icon(Lucide.SEARCH),
				},
				{ },
				{
					.label = "Cut",
					.keys = s.command_keys(CUT),
					.on = cx.handler(&Workspace.edit, kit::TextAction.CUT),
					.icon = qbui::icon(Lucide.SCISSORS),
				},
				{
					.label = "Copy",
					.keys = s.command_keys(COPY),
					.on = cx.handler(&Workspace.edit, kit::TextAction.COPY),
					.icon = qbui::icon(Lucide.COPY),
				},
				{
					.label = "Paste",
					.keys = s.command_keys(PASTE),
					.on = cx.handler(&Workspace.edit, kit::TextAction.PASTE),
					.icon = qbui::icon(Lucide.CLIPBOARD),
				},
				{ },
				{
					.label = "Select All",
					.keys = s.command_keys(SELECT_ALL),
					.on = cx.handler(&Workspace.edit, kit::TextAction.SELECT_ALL),
				},
			}
		);
		return;
	}
	cx.show_menu(
		{
			{
				.label = "Find…",
				.keys = s.command_keys(FIND),
				.on = cx.handler(&Workspace.open_find),
				.icon = qbui::icon(Lucide.SEARCH),
			},
			{ },
			{
				.label = "Cut",
				.keys = s.command_keys(CUT),
				.on = cx.handler(&Workspace.edit, kit::TextAction.CUT),
				.icon = qbui::icon(Lucide.SCISSORS),
			},
			{
				.label = "Copy",
				.keys = s.command_keys(COPY),
				.on = cx.handler(&Workspace.edit, kit::TextAction.COPY),
				.icon = qbui::icon(Lucide.COPY),
			},
			{
				.label = "Paste",
				.keys = s.command_keys(PASTE),
				.on = cx.handler(&Workspace.edit, kit::TextAction.PASTE),
				.icon = qbui::icon(Lucide.CLIPBOARD),
			},
			{ },
			{
				.label = "Select All",
				.keys = s.command_keys(SELECT_ALL),
				.on = cx.handler(&Workspace.edit, kit::TextAction.SELECT_ALL),
			},
		}
	);
}

<* Render the workspace: title bar, menus, dockable panels, status bar and dialogs. *>
fn void Workspace.render(&self, Cx* cx) {
	Theme* t = cx.theme();
	self.tasks.git_color_modified = t.warning;
	self.tasks.git_color_added = t.success;
	self.tasks.git_color_deleted = t.danger;
	self.tasks.git_color_renamed = t.primary;
	kit::Dock* dock = self.dock.get(cx)!!;

	bool any_modified = false;
	sz modified_count = 0;
	foreach (i, &tab : self.tabs) {
		kit::Editor* ed = tab.editor.get(cx)!!;
		bool mod = ed.modified();
		if (mod) {
			any_modified = true;
			modified_count++;
		}
		sync_dock_document_tab(self, dock, (sz)i, mod);
	}
	Tab* active = self.active_tab();
	kit::Editor* active_ed = active ? active.editor.get(cx)!! : null;
	bool active_modified = active_ed ? active_ed.modified() : false;
	if (self.startup_settings_warning.len) {
		self.toaster.show(
			cx,
			{
				.title = "Settings error",
				.description = self.startup_settings_warning,
				.kind = ERROR,
				.duration = kit::TOAST_FOREVER,
				.action = "Output",
				.on_action = cx.handler(&Workspace.show_output),
			}
		);
		replace_string(&self.startup_settings_warning, "");
	}
	lsp_ensure_started(self, cx);

	if (self.pending != NONE) {
		sz idx = find_tab_by_id(self, self.pending_tab);
		if (idx < 0 || !self.tabs[idx].editor.get(cx)!!.modified()) {
			self.pending = NONE;
			self.pending_tab = 0;
		}
	}

	String title_path = active ? (active.path.len ? active.path : "untitled") : "";
	cx.set_title(window_title(title_path, tmem, self.root_dir));
	cx.set_edited(any_modified);
	cx.guard_close(cx.handler(&Workspace.request_close), when: any_modified);

	bool pal_open = self.palette_open(cx);
	set_menus(self, cx, t, dock, active != null, pal_open);
	self.dock.on_close(cx, cx.handler(&Workspace.dock_close_document));
	self.dock.on_change(cx, cx.handler(&Workspace.dock_active_changed));
	self.dock.on_menu(cx, cx.handler(&Workspace.dock_tab_menu));
	self.tree.on_change(cx, cx.handler(&Workspace.open_tree_selection));
	self.tree.on_menu(cx, cx.handler(&Workspace.file_tree_menu));
	self.palette.on_change(cx, cx.handler(&Workspace.palette_confirmed));
	self.palette.on_dismiss(cx, cx.handler(&Workspace.palette_dismissed));
	self.find_input.on_change(cx, cx.handler(&Workspace.find_query_changed));
	foreach (&tab : self.tabs) {
		tab.editor.on_change(cx, cx.handler(&Workspace.editor_changed, tab.id));
		tab.editor.on_completion_asked(cx, cx.handler(&Workspace.completion_asked, tab.id));
		tab.editor.on_hover_asked(cx, cx.handler(&Workspace.hover_asked, tab.id));
	}

	Style root_style = {
		.flex = COLUMN,
		.grow = 1,
		.bg = t.background,
		.border = env::DARWIN ? 0 : 1,
		.border_color = t.border,
	};
	cx.@div(root_style) {
		render_title_bar(self, cx, active, active_modified);
		cx.view(self.bar);
		kit::@dock(cx, self.dock, look_of: &workspace_dock_look ; String id) {
			switch (id) {
				case PANEL_FILES: render_files_panel(self, cx, t);
				case PANEL_EDITOR: render_empty_editor(self, cx, t);
				case PANEL_PROBLEMS: render_problems_panel(self, cx, t);
				case PANEL_OUTPUT: render_output_panel(self, cx, t);
				case PANEL_SEARCH: render_search_panel(self, cx, t);
				default: render_document_pane(self, cx, t, dock, id, active);
			}
		};
		render_status_bar(self, cx, dock, active, active_ed, t, active_modified);
		kit::toasts(cx, self.toaster, WORKSPACE_TOAST_STACK, look_of: &workspace_toast_look);
		cx.view(self.palette);
		if (self.settings_open) render_settings_modal(self, cx, t);
		if (self.pending != NONE) render_unsaved_dialog(self, cx, t, modified_count);
	};
}

macro Tab make_tab(Workspace* self, ctx, String path, String text) @private {
	entity::Handle{kit::Editor} editor_handle = entity::create(ctx, make_tab_editor(self, text));
	return finish_tab(self, editor_handle, editor_handle.get(ctx)!!, path, text);
}

fn kit::Editor make_tab_editor(Workspace* self, String text) @private {
	kit::Editor code = kit::editor(text, self.font, 0);
	code.look_of = &editor_look;
	code.completion_look_of = &completion_look;
	code.complete_words = true;
	code.wrap = self.wrap;
	if (self.settings) self.settings.apply_to_editor(&code);
	return code;
}

fn Tab finish_tab(
	Workspace* self,
	entity::Handle{kit::Editor} editor_handle,
	kit::Editor* ed,
	String path,
	String text
) @private {
	TabSyntax* state = alloc::new(
		mem,
		TabSyntax,
		{
			.workspace = self.handle,
			.settings = self.settings,
			.find = self.find_state,
			.engine = self.syntax,
			.editor = ed,
			.buffer = &ed.buffer,
		}
	);
	state.tree.init(mem, syntax::language_for_path(path));
	state.tree.parse(self.syntax, text);
	state.diagnostics.init(mem);
	state.symbols.init(mem);
	state.git_marks.init(mem);

	ed.hook_data = state;
	ed.highlight = &workspace_editor_highlight;
	ed.marker = &workspace_editor_marker;
	ed.marker_width = DIAGNOSTIC_GUTTER_WIDTH;
	ed.buffer.on_change = &workspace_buffer_changed;

	ulong id = self.next_tab_id++;
	Tab tab = {
		.id = id,
		.dock_panel = -1,
		.editor = editor_handle,
		.path = path.len ? path.copy(mem) : (String) { },
		.disk_stamp = path.len ? probe_file_stamp(path) : (FileStamp) { },
		.syntax = state,
	};
	lsp_configure_tab_editor(&tab, ed, self.lsp.enabled);
	return tab;
}

fn void free_tab_syntax(TabSyntax* state) @private {
	if (!state) return;
	foreach (&d : state.diagnostics) d.free(mem);
	state.diagnostics.free();
	syntax::free_document_symbols(&state.symbols, mem);
	state.symbols.free();
	state.git_marks.free();
	state.tree.free();
	alloc::free(mem, state);
}

fn void replace_string(String* dst, String src) @private {
	if (dst.ptr == src.ptr && dst.len == src.len) return;
	String copy = src.len ? src.copy(mem) : (String) { };
	if (dst.ptr) dst.free(mem);
	*dst = copy;
}

fn String normalized_path(String raw) @private {
	if (try p = path::tnew(raw)) return p;
	return raw;
}

fn sz find_tab_by_path(Workspace* self, String path) @private {
	if (!path.len) return -1;
	foreach (i, &tab : self.tabs) {
		if (tab.path.len && tab.path == path) return i;
	}
	return -1;
}

fn sz find_tab_by_id(Workspace* self, ulong id) @private {
	foreach (i, &tab : self.tabs) {
		if (tab.id == id) return i;
	}
	return -1;
}

fn sz find_tab_by_dock_panel(Workspace* self, int panel) @private {
	if (panel < 0) return -1;
	foreach (i, &tab : self.tabs) {
		if (tab.dock_panel == panel) return i;
	}
	return -1;
}

fn String tab_dock_id(Tab* tab, Allocator allocator) @private {
	if (tab.path.len) return tab.path.copy(allocator);
	return string::format(allocator, "untitled:%d", tab.id);
}

fn void open_tab_in_dock(kit::Dock* dock, Tab* tab) @private {
	@pool() {
		String doc_id = tab_dock_id(tab, tmem);
		String name = file_name(tab.path);
		tab.dock_panel = dock.open(doc_id, name, kit::file_icon(name));
	};
}

fn void sync_dock_document_tab(Workspace* self, kit::Dock* dock, sz index, bool modified) @private {
	Tab* tab = &self.tabs[index];
	if (tab.dock_panel < 0 || tab.dock_panel >= dock.panels.len()) return;
	headless::DockPanel* p = &dock.panels[tab.dock_panel];
	if (!p.document || !p.id.len) return;
	String name = file_name(tab.path);
	String detail = tab_parent_hint(self, index);
	p.modified = modified;
	p.icon = kit::file_icon(name);
	if (p.title != name || p.detail != detail) dock.rename(tab.dock_panel, name, detail);
}

fn sz first_modified_tab(Workspace* self, Cx* cx) @private {
	foreach (i, &tab : self.tabs) {
		if (tab.editor.get(cx)!!.modified()) return i;
	}
	return -1;
}

fn bool can_reuse_empty_tab(Workspace* self, Cx* cx) @private {
	if (self.tabs.len() != 1) return false;
	Tab* tab = &self.tabs[0];
	if (tab.path.len) return false;
	kit::Editor* e = tab.editor.get(cx)!!;
	return !e.modified() && e.buffer.text.len() == 0;
}

fn void sync_tree_active(Workspace* self, Cx* cx) @private {
	String path = self.active_path();
	self.tree.@change(cx ; kit::FileTree* ft) {
		ft.set_active(path);
	};
}

fn bool save_tab_to(Workspace* self, Cx* cx, sz index, String path) @private {
	Tab* tab = &self.tabs[index];
	@pool() {
		if (catch err = file::save(path, tab.editor.get(cx)!!.text(tmem))) {
			logging::error("cannot write %s: %s", path, err);
			self.set_status(string::tformat("Cannot write %s: %s", file_name(path), err), is_error: true);
			self.toaster.show(
				cx,
				{
					.title = "Could not save file",
					.description = string::tformat("%s: %s", file_name(path), err),
					.kind = ERROR,
				}
			);
			return false;
		}
		replace_string(&tab.path, normalized_path(path));
		tab.disk_stamp = probe_file_stamp(tab.path);
		tab.disk_conflict = false;
		tab.syntax.tree.set_language(syntax::language_for_path(tab.path));
	};
	tab.editor.@change(cx ; e) {
		e.mark_saved();
	};
	int panel = tab.dock_panel;
	if (panel >= 0) {
		self.dock.@change(cx ; kit::Dock* d) {
			@pool() {
				String name = file_name(tab.path);
				String detail = tab_parent_hint(self, index);
				String new_id = tab_dock_id(tab, tmem);
				int clash = d.find(new_id);
				if (clash >= 0 && clash != panel) new_id = string::tformat("%s#%d", tab.path, tab.id);
				d.rename(panel, name, detail, id: new_id);
				d.panels[panel].icon = kit::file_icon(name);
				d.panels[panel].modified = false;
			};
		};
	}
	lsp_tab_saved(self, cx, tab);
	if (index == self.active) sync_tree_active(self, cx);
	self.set_status("Saved");
	logging::info("saved %s", tab.path);
	@pool() {
		self.append_output(string::tformat("saved %s", tab.path));
		self.toaster.show(
			cx,
			{
				.title = "Saved",
				.description = display_path(tab.path, self.root_dir),
				.kind = SUCCESS,
				.duration = qbui::ms(2500),
			}
		);
	};
	if (is_active_settings_file(self, tab.path)) {
		self.reload_settings(cx, from_watcher: false);
	}
	schedule_git_refresh(self, cx);
	if (self.settings && self.settings.editor.format_on_save && tab.syntax
		&& tab.syntax.tree.language == syntax::Language.C3
		&& tab.path.len) {
		@pool() {
			String[2] fmt_argv = { "c3fmt", tab.path };
			spawn_workspace_task(self, cx, "Format on Save", fmt_argv[..], reload_path: tab.path);
		};
	}
	return true;
}

fn bool write_tab(Workspace* self, Cx* cx, sz index, bool ask) @private {
	Tab* tab = &self.tabs[index];
	if (!ask && tab.path.len) return save_tab_to(self, cx, index, tab.path);
	@pool() {
		String dir = directory_of(tab.path);
		if (!dir.len) dir = self.root_dir;
		String[] paths = cx.choose_files(
			{
				.kind = SAVE,
				.title = "Save",
				.directory = dir,
				.name = file_name(tab.path),
			}
		);
		if (!paths.len) return false;
		return save_tab_to(self, cx, index, paths[0]);
	};
}

fn void remove_tab(Workspace* self, Cx* cx, sz index) @private {
	Tab tab = self.tabs[index];
	int panel = tab.dock_panel;
	lsp_tab_closed(self, cx, &tab);
	if (tab.path.ptr) tab.path.free(mem);
	if (try ed = tab.editor.get(cx)) {
		ed.hook_data = null;
		ed.highlight = null;
		ed.marker = null;
		ed.buffer.on_change = null;
	}
	if (tab.syntax) tab.syntax.editor = null;
	free_tab_syntax(tab.syntax);
	(void)tab.editor.release(cx);
	self.tabs.remove_at(index);

	int next_dock_active = -1;
	self.dock.@change(cx ; kit::Dock* d) {
		if (panel >= 0) d.remove(panel);
		next_dock_active = d.active;
	};

	sz next_idx = find_tab_by_dock_panel(self, next_dock_active);
	if (next_idx >= 0) {
		self.active = next_idx;
	} else if (!self.tabs.len()) {
		self.active = -1;
	} else if (self.active > index) {
		self.active--;
	} else if (self.active >= self.tabs.len()) {
		self.active = self.tabs.len() - 1;
	}
	sync_tree_active(self, cx);
	if (self.active >= 0) cx.focus(self.tabs[self.active].editor);
}

fn void advance_window_close(Workspace* self, Cx* cx) @private {
	sz next = first_modified_tab(self, cx);
	if (next >= 0) {
		self.active = next;
		self.pending_tab = self.tabs[next].id;
		int panel = self.tabs[next].dock_panel;
		self.dock.@change(cx ; kit::Dock* d) {
			if (panel >= 0) d.activate(panel);
		};
		sync_tree_active(self, cx);
		return;
	}
	self.pending = NONE;
	self.pending_tab = 0;
	cx.close_window();
}

fn String tab_parent_hint(Workspace* self, sz index) @private {
	String path = self.tabs[index].path;
	if (!path.len) return "";
	String name = file_name(path);
	foreach (i, &other : self.tabs) {
		if (i == index || !other.path.len) continue;
		if (file_name(other.path) == name) {
			String parent = directory_of(path);
			return parent.len ? file_name(parent) : "";
		}
	}
	return "";
}

fn void render_title_bar(Workspace* self, Cx* cx, Tab* active, bool active_modified) @private {
	Theme* t = cx.theme();
	String workspace_label = self.root_dir.len ? file_name(self.root_dir) : "qbed";
	String document_label = active ? display_path(active.path, self.root_dir) : "";
	kit::TitleBarLook look = workspace_title_bar_look(t);
	headless::TitleBar bar = {
		.title = workspace_label,
		.detail = document_label,
		.modified = active_modified,
		.on_minimize = cx.on_click(fn void (Workspace* s, Cx* c) {
		c.minimize_window();
		c.skip_render();
	}), .on_maximize = cx.on_click(fn void (Workspace* s, Cx* c) {
		c.toggle_maximized();
		c.skip_render();
	}), .on_close = cx.on_click(fn void (Workspace* s, Cx* c) {
		c.request_close();
		c.skip_render();
	}), };
	headless::@title_bar(cx, bar, look) {
		if (self.root_dir.len) cx.icon(Lucide.FOLDER, { .w = 12, .color = t.muted });
		cx.text(workspace_label, look.title);
		if (document_label.len) {
			cx.text("—", look.detail);
			cx.text(document_label, look.detail);
		}
		if (active_modified) cx.box(look.modified);
		cx.box({ .grow = 1 });
		Style action_btn = {
			.flex = ROW,
			.align = CENTER,
			.gap = t.space,
			.h = 20,
			.px = t.space * 1.5f,
			.rounded = t.radius.sm,
			.hover = { .bg = t.hover },
			.cursor = POINTER,
		};
		String quick_keys = self.settings ? self.settings.command_keys(QUICK_OPEN_FILE) : "";
		kit::@tooltip(cx, "Quick Open File") {
			headless::@button(cx, action_btn, cx.on_click(&Workspace.open_file_search)) {
				cx.icon(Lucide.SEARCH, { .w = 11, .color = t.muted });
				if (quick_keys.len) {
					cx.text(
						kit::format_chord(quick_keys),
						{ .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
					);
				}
			};
		};
		kit::@tooltip(cx, "Command Palette") {
			headless::@button(cx, action_btn, cx.on_click(&Workspace.open_command_palette)) {
				cx.icon(Lucide.COMMAND, { .w = 11, .color = t.muted });
			};
		};
	};
}

fn void close_palette(Workspace* self, Cx* cx) @private {
	self.palette_mode = NONE;
	self.palette.@change(cx ; kit::CommandPalette* pal) {
		pal.close();
	};
}

fn void restore_editor_focus(Workspace* self, Cx* cx) @private {
	if (self.active >= 0) cx.focus(self.tabs[self.active].editor);
}

fn void apply_loaded_themes(Workspace* self, Cx* cx) @private {
	bool was_dark = cx.theme().dark;
	cx.set_theme(was_dark ? self.settings.dark_theme : self.settings.light_theme, qbui::ms(0));
	if (self.follows_system_theme) {
		cx.follow_system_theme(self.settings.light_theme, self.settings.dark_theme);
	}
}

fn void report_settings_warnings(Workspace* self, List{String}* warnings) @private {
	if (!warnings.len()) return;
	foreach (w : *warnings) {
		logging::warn("%s", w);
		self.append_output(w);
	}
	if (warnings.len() == 1) {
		self.set_status((*warnings)[0], is_error: true);
	} else {
		@pool() {
			self.set_status(
				string::tformat("%s (+%d more in Output)", (*warnings)[0], warnings.len() - 1),
				is_error: true
			);
		};
	}
}

fn bool is_settings_file_name(String name) @private {
	return name.compare_to_ignore_case(
		SETTINGS_FILE_NAME
	) == 0 || name.compare_to_ignore_case(THEMES_FILE_NAME) == 0 || name.compare_to_ignore_case(KEYMAP_FILE_NAME) == 0;
}

fn bool is_watched_settings_change(FileChange change) @private {
	if (change.is_dir) return false;
	if (change.path.len && is_settings_file_name(file_name(change.path))) return true;
	if (change.old_path.len && is_settings_file_name(file_name(change.old_path))) return true;
	return false;
}

fn bool is_active_settings_file(Workspace* self, String saved_path) @private {
	if (!self.settings || !self.settings.config_dir.len || !saved_path.len) return false;
	@pool() {
		String saved_key = canonical_file_key(tmem, saved_path);
		if (try sp = settings_file_path(tmem, SETTINGS_FILE_NAME, self.settings.config_dir)) {
			if (canonical_file_key(tmem, sp) == saved_key) return true;
		}
		if (try tp = settings_file_path(tmem, THEMES_FILE_NAME, self.settings.config_dir)) {
			if (canonical_file_key(tmem, tp) == saved_key) return true;
		}
		if (try kp = settings_file_path(tmem, KEYMAP_FILE_NAME, self.settings.config_dir)) {
			if (canonical_file_key(tmem, kp) == saved_key) return true;
		}
	};
	return false;
}

fn bool matches_command_chord(Settings* settings, CommandId id, KeyEvent event) @private {
	if (!settings) return false;
	String keys = settings.command_keys(id);
	if (!keys.len) return false;
	if (try c = qbui::chord(keys)) return c.matches(event);
	return false;
}

fn void set_menus(Workspace* self, Cx* cx, Theme* t, kit::Dock* dock, bool has_tab, bool pal_open) @private {
	MenuItem[] file = build_menu_group(self, cx, t, FILE, dock, has_tab, pal_open);
	MenuItem[] edit = build_menu_group(self, cx, t, EDIT, dock, has_tab, pal_open);
	MenuItem[] view = build_menu_group(self, cx, t, VIEW, dock, has_tab, pal_open);
	cx.set_menu_bar(
		{
			{ .label = "File", .items = file },
			{ .label = "Edit", .items = edit },
			{ .label = "View", .items = view },
		}
	);
}

fn MenuItem[] build_menu_group(
	Workspace* self,
	Cx* cx,
	Theme* t,
	CommandGroup group,
	kit::Dock* dock,
	bool has_tab,
	bool pal_open
) @private {
	bool confirm_modal = self.pending != NONE;
	int search_panel = dock.find(PANEL_SEARCH);
	int problems_panel = dock.find(PANEL_PROBLEMS);
	int output_panel = dock.find(PANEL_OUTPUT);
	List{MenuItem} out;
	out.tinit();
	foreach (spec : WORKSPACE_COMMANDS) {
		if (spec.group != group) continue;
		if (spec.separator_before) out.push({ });
		bool disabled = confirm_modal;
		if (!disabled && pal_open) {
			bool keep_for_palette = spec.id == COMMAND_PALETTE || spec.id == QUICK_OPEN_FILE || spec.is_edit;
			disabled = !keep_for_palette;
		} else if (!disabled && spec.needs_tab && !has_tab) {
			disabled = true;
		}
		bool checked = false;
		On on = cx.handler(&Workspace.run_command, spec.id);
		switch (spec.id) {
			case TOGGLE_SIDEBAR:
				checked = dock_left_sidebar_showing(dock);
				on = cx.handler(&Workspace.toggle_sidebar);
			case TOGGLE_SEARCH:
				checked = search_panel >= 0 && dock.showing(search_panel);
				if (search_panel >= 0) on = cx.handler(self.dock, &kit::Dock.toggle, search_panel);
			case TOGGLE_PROBLEMS:
				checked = problems_panel >= 0 && dock.showing(problems_panel);
				if (problems_panel >= 0) on = cx.handler(self.dock, &kit::Dock.toggle, problems_panel);
			case TOGGLE_OUTPUT:
				checked = output_panel >= 0 && dock.showing(output_panel);
				if (output_panel >= 0) on = cx.handler(self.dock, &kit::Dock.toggle, output_panel);
			case TOGGLE_WRAP: checked = self.wrap;
			case TOGGLE_WHITESPACE: checked = self.settings && self.settings.editor.show_whitespace != NONE;
			case DARK_THEME: checked = !self.follows_system_theme && t.dark;
			case LIGHT_THEME: checked = !self.follows_system_theme && !t.dark;
			case FOLLOW_SYSTEM_THEME: checked = self.follows_system_theme;
			default: break;
		}
		out.push(
			{
				.label = spec.menu_label,
				.keys = self.settings.command_keys(spec.id),
				.on = on,
				.disabled = disabled,
				.checked = checked,
				.icon = command_icon(spec.id),
			}
		);
	}
	return out.array_view();
}

fn void render_files_panel(Workspace* self, Cx* cx, Theme* t) @private {
	render_files_panel_with_actions(self, cx, t);
}

fn void render_document_pane(Workspace* self, Cx* cx, Theme* t, kit::Dock* dock, String id, Tab* active) @private {
	sz idx = find_tab_by_dock_panel(self, dock.find(id));
	if (idx < 0) return render_empty_editor(self, cx, t);
	Tab* tab = &self.tabs[idx];
	cx.@div({ .flex = COLUMN, .grow = 1, .bg = t.background }) {
		render_breadcrumbs_bar(self, cx, t, tab);
		render_signature_help_bar(self, cx, t, tab);
		if (active && tab.id == active.id) render_inline_editor_bar(self, cx, t, tab);
		cx.@div(
			{ .flex = COLUMN, .grow = 1 },
			cx.on_focus(&Workspace.focus_tab, tab.id),
			cx.on_right_click(&Workspace.context_menu_for_tab, tab.id),
			cx.on_key_down(&Workspace.editor_pane_key)
		) {
			cx.view(tab.editor);
		};
	};
}

fn void render_problems_panel(Workspace* self, Cx* cx, Theme* t) @private {
	Tab* active = self.active_tab();
	ProblemsFilter filter = self.tasks.problems_filter;
	cx.@div({ .flex = COLUMN, .grow = 1, .bg = t.background }) {
		cx.@div(
			{
				.flex = ROW,
				.align = CENTER,
				.gap = t.space,
				.px = t.space * 3,
				.py = t.space,
				.bg = t.surface,
			}
		) {
			render_search_flag_btn(
				cx,
				t,
				"All",
				"Show all problems",
				filter == ALL,
				cx.on_click(&Workspace.set_problems_filter, ProblemsFilter.ALL)
			);
			render_search_flag_btn(
				cx,
				t,
				"Errors",
				"Show errors only",
				filter == ERRORS_ONLY,
				cx.on_click(&Workspace.set_problems_filter, ProblemsFilter.ERRORS_ONLY)
			);
			render_search_flag_btn(
				cx,
				t,
				"Current File",
				"Show problems in active file only",
				filter == ACTIVE_FILE,
				cx.on_click(&Workspace.set_problems_filter, ProblemsFilter.ACTIVE_FILE)
			);
		};
		cx.box({ .h = 1, .bg = t.border });
		Style scroll_style = {
			.flex = COLUMN,
			.grow = 1,
			.bg = t.background,
			.py = t.space,
			.scroll = &self.problems_scroll,
			.scroll_bar = { .width = 5, .color = t.muted.alpha(72), .mode = AUTO_HIDE },
		};
		cx.@div(scroll_style) {
			sz shown = 0;
			foreach (&tab : self.tabs) {
				if (!tab.syntax || !tab.syntax.diagnostics.len()) continue;
				if (filter == ACTIVE_FILE && (!active || tab.id != active.id)) continue;
				String file_label = display_path(tab.path, self.root_dir);
				foreach (di, &d : tab.syntax.diagnostics) {
					if (filter == ERRORS_ONLY && d.severity != ERROR) continue;
					render_problem_row(cx, t, d, file_label, { .tab_id = tab.id, .diag_index = di });
					shown++;
				}
			}
			if (filter != ACTIVE_FILE) {
				@pool() {
					foreach (ui, uri : self.lsp.diagnostic_uris) {
						String fs_path = lsp::uri_to_path(tmem, uri);
						if (is_open_in_tabs(self, fs_path)) continue;
						List{lsp::Diagnostic}? list = self.lsp.diagnostics.get(uri);
						if (catch list) continue;
						if (!list.len()) continue;
						String file_label = display_path(fs_path, self.root_dir);
						foreach (di, &d : list) {
							if (filter == ERRORS_ONLY && d.severity != ERROR) continue;
							render_problem_row(cx, t, d, file_label, { .uri_index = ui, .diag_index = di });
							shown++;
						}
					}
				};
			}
			if (!shown) {
				cx.text(
					"No problems.",
					{ .px = t.space * 3, .py = t.space, .color = t.muted, .font_size = t.font_size.sm }
				);
			}
		};
	};
}

fn void render_problem_row(Cx* cx, Theme* t, lsp::Diagnostic* d, String file_label, ProblemClick click) @private {
	Style row_style = {
		.flex = ROW,
		.align = CENTER,
		.gap = t.space * 2,
		.px = t.space * 3,
		.py = t.space,
		.hover = { .bg = t.hover },
		.cursor = POINTER,
	};
	Color color = diagnostic_color(t, d.severity);
	Lucide icon = diagnostic_icon(d.severity);
	cx.@div(row_style, cx.on_click(&Workspace.open_problem, click)) {
		cx.icon(icon, { .w = 12, .color = color });
		cx.text(d.message, { .color = t.text, .font_size = t.font_size.sm, .ellipsis = true, .grow = 1 });
		cx.textf(
			"%s:%d:%d",
			file_label,
			d.range.start.line + 1,
			d.range.start.character + 1,
			style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
		);
	};
}

fn bool is_open_in_tabs(Workspace* self, String fs_path) @private {
	if (!fs_path.len) return false;
	String target_key = canonical_file_key(tmem, fs_path);
	foreach (&tab : self.tabs) {
		if (tab.path.len && canonical_file_key(tmem, tab.path) == target_key) return true;
	}
	return false;
}

fn void render_output_panel(Workspace* self, Cx* cx, Theme* t) @private {
	render_virtualized_output_panel(self, cx, t);
}

fn void render_empty_editor(Workspace* self, Cx* cx, Theme* t) @private {
	cx.@div({ .flex = COLUMN, .grow = 1, .align = CENTER, .justify = CENTER, .gap = t.space * 2, .p = t.space * 6 }) {
		cx.text(
			self.root_dir.len ? file_name(self.root_dir) : "qbed",
			{ .color = t.muted, .font_size = t.font_size.lg }
		);
		cx.text(
			self.root_dir.len ? "Select a file from the sidebar or create a new file."
				: "Open a file or create a new file.",
			{ .color = t.muted, .font_size = t.font_size.sm }
		);
		cx.@div({ .flex = ROW, .gap = t.space * 2, .pt = t.space }) {
			kit::button(cx, "New File", cx.on_click(&Workspace.new_file), GHOST, icon: qbui::icon(Lucide.FILE_PLUS));
			kit::button(cx, "Open…", cx.on_click(&Workspace.open), GHOST, icon: qbui::icon(Lucide.FOLDER_OPEN));
		};
	};
}

fn void render_status_icon_toggle(Cx* cx, Theme* t, On on, bool active, Icon icon, String tip) @private {
	Style style = {
		.w = 24,
		.h = 22,
		.align = CENTER,
		.justify = CENTER,
		.rounded = t.radius.sm,
		.bg = active ? t.selection : { },
		.color = active ? t.text : t.muted,
		.border = 1,
		.border_color = { },
		.hover = { .bg = active ? t.selection : t.hover },
		.focused = { .border_color = t.focus },
		.cursor = POINTER,
	};
	kit::@tooltip(cx, tip) {
		headless::@button(cx, style, on) {
			cx.icon(icon, { .w = 14 });
		};
	};
}

fn void render_status_panel_toggle(
	Cx* cx,
	Theme* t,
	entity::Handle{kit::Dock} dock,
	int panel,
	bool active,
	Icon icon,
	String tip
) @private {
	if (panel < 0) return;
	render_status_icon_toggle(cx, t, cx.on_click(dock, &kit::Dock.toggle, panel), active, icon, tip);
}

fn void render_status_bar(
	Workspace* self,
	Cx* cx,
	kit::Dock* dock,
	Tab* active,
	kit::Editor* e,
	Theme* t,
	bool modified
) @private {
	Style pill = {
		.px = t.space * 1.5f,
		.py = t.space / 2,
		.rounded = t.radius.sm,
		.hover = { .bg = t.hover },
		.cursor = POINTER,
	};
	int search_panel = dock.find(PANEL_SEARCH);
	int problems_panel = dock.find(PANEL_PROBLEMS);
	int output_panel = dock.find(PANEL_OUTPUT);

	cx.box({ .h = 1, .bg = t.border });
	cx.@div({ .flex = ROW, .align = CENTER, .h = 28, .px = t.space * 2, .gap = t.space * 2, .bg = t.surface }) {
		render_status_icon_toggle(
			cx,
			t,
			cx.on_click(&Workspace.toggle_sidebar),
			dock_left_sidebar_showing(dock),
			qbui::icon(Lucide.PANEL_LEFT),
			"Toggle Sidebar"
		);
		cx.box({ .w = 1, .h = 14, .bg = t.border });
		if (self.tasks.git_branch.len) {
			cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space }) {
				cx.icon(Lucide.GIT_BRANCH, { .w = 12, .color = t.muted });
				cx.text(self.tasks.git_branch, { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
			};
			cx.box({ .w = 1, .h = 14, .bg = t.border });
		}
		cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2, .grow = 1 }) {
			if (modified) cx.box({ .w = 6, .h = 6, .rounded = 3, .bg = t.primary });
			String label = active ? display_path(active.path, self.root_dir)
				: (self.root_dir.len ? file_name(self.root_dir) : "qbed");
			cx.text(label, { .color = t.text, .font_size = t.font_size.sm, .ellipsis = true });
			if (self.status.len) {
				cx.text(
					self.status,
					{
						.color = self.status_error ? t.danger : t.muted,
						.font_size = t.font_size.sm,
						.nowrap = true,
					}
				);
			} else if (active && e) {
				CaretPosition pos = caret_position(e);
				lsp::Diagnostic* line_diag = first_diagnostic_on_line(active, pos.line - 1);
				if (line_diag && line_diag.message.len) {
					cx.text(
						line_diag.message,
						{
							.color = diagnostic_color(t, line_diag.severity),
							.font_size = t.font_size.sm,
							.ellipsis = true,
						}
					);
				}
			}
		};
		cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2 }) {
			if (active) {
				DiagnosticCounts counts = tab_diagnostic_counts(active);
				if (counts.errors > 0 || counts.warnings > 0) {
					cx.@div(
						{
							.flex = ROW,
							.align = CENTER,
							.gap = t.space * 1.5f,
							.px = t.space * 1.5f,
							.py = t.space / 2,
							.rounded = t.radius.sm,
							.hover = { .bg = t.hover },
							.cursor = POINTER,
						},
						cx.on_click(&Workspace.next_diagnostic)
					) {
						if (counts.errors > 0) {
							cx.icon(Lucide.CIRCLE_X, { .w = 12, .color = t.danger });
							cx.textf(
								"%d",
								counts.errors,
								style: { .color = t.danger, .font_size = t.font_size.sm, .nowrap = true }
							);
						}
						if (counts.warnings > 0) {
							cx.icon(Lucide.TRIANGLE_ALERT, { .w = 12, .color = t.warning });
							cx.textf(
								"%d",
								counts.warnings,
								style: { .color = t.warning, .font_size = t.font_size.sm, .nowrap = true }
							);
						}
					};
				}
			}
			if (e) {
				CaretPosition pos = caret_position(e);
				SelectionStats sel = selection_stats(e);
				kit::@tooltip(cx, "Go to Line") {
					cx.@div(pill, cx.on_click(&Workspace.open_go_to_line)) {
						if (e.selections.len() > 1) {
							cx.textf(
								"Ln %d, Col %d (%d carets)",
								pos.line,
								pos.column,
								e.selections.len(),
								style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
							);
						} else if (sel.bytes > 0 && sel.lines > 1) {
							cx.textf(
								"Ln %d, Col %d (%d lines, %d sel)",
								pos.line,
								pos.column,
								sel.lines,
								sel.bytes,
								style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
							);
						} else if (sel.bytes > 0) {
							cx.textf(
								"Ln %d, Col %d (%d sel)",
								pos.line,
								pos.column,
								sel.bytes,
								style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
							);
						} else {
							cx.textf(
								"Ln %d, Col %d",
								pos.line,
								pos.column,
								style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
							);
						}
					};
				};
			}
			if (active && e) {
				cx.text(
					active.syntax.tree.language.display_name,
					{ .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
				);
				bool crlf = buffer_has_crlf(&e.buffer.text);
				kit::@tooltip(cx, "Toggle Line Endings (LF / CRLF)") {
					cx.@div(pill, cx.on_click(&Workspace.toggle_line_endings)) {
						cx.text(
							crlf ? "CRLF" : "LF",
							{ .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
						);
					};
				};
			}
			if (self.settings) {
				kit::@tooltip(cx, "Toggle Spaces / Tabs Indentation") {
					cx.@div(pill, cx.on_click(&Workspace.toggle_insert_spaces)) {
						cx.textf(
							"%s: %d",
							self.settings.editor.insert_spaces ? "Spaces" : "Tabs",
							self.settings.editor.tab_width,
							style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
						);
					};
				};
				kit::@tooltip(cx, "Cycle Show Whitespace") {
					cx.@div(pill, cx.on_click(&Workspace.cycle_whitespace)) {
						cx.textf(
							"WS: %s",
							self.settings.editor.show_whitespace.label,
							style: {
								.color = self.settings.editor.show_whitespace != NONE ? t.primary : t.muted,
								.font_size = t.font_size.sm,
								.nowrap = true,
							}
						);
					};
				};
			}
			cx.@div(pill, cx.on_click(&Workspace.toggle_wrap)) {
				cx.text(
					self.wrap ? "Wrap" : "No Wrap",
					{ .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
				);
			};
			cx.@div(pill, cx.on_click(&Workspace.toggle_theme)) {
				cx.text(t.dark ? "Dark" : "Light", { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
			};
			cx.box({ .w = 1, .h = 14, .bg = t.border });
			cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space / 2 }) {
				render_status_panel_toggle(
					cx,
					t,
					self.dock,
					search_panel,
					search_panel >= 0 && dock.showing(search_panel),
					qbui::icon(Lucide.SEARCH),
					"Toggle Search"
				);
				render_status_panel_toggle(
					cx,
					t,
					self.dock,
					problems_panel,
					problems_panel >= 0 && dock.showing(problems_panel),
					qbui::icon(Lucide.TRIANGLE_ALERT),
					"Toggle Problems"
				);
				render_status_panel_toggle(
					cx,
					t,
					self.dock,
					output_panel,
					output_panel >= 0 && dock.showing(output_panel),
					qbui::icon(Lucide.TERMINAL),
					"Toggle Output"
				);
				Style settings_btn = {
					.w = 24,
					.h = 22,
					.align = CENTER,
					.justify = CENTER,
					.rounded = t.radius.sm,
					.bg = self.settings_open ? t.selection : { },
					.color = self.settings_open ? t.text : t.muted,
					.border = 1,
					.border_color = { },
					.hover = { .bg = self.settings_open ? t.selection : t.hover },
					.focused = { .border_color = t.focus },
					.cursor = POINTER,
				};
				kit::@tooltip(cx, "Settings") {
					headless::@button(cx, settings_btn, cx.on_click(&Workspace.open_settings)) {
						cx.icon(Lucide.SETTINGS, { .w = 13 });
					};
				};
			};
		};
	};
}

fn void render_unsaved_dialog(Workspace* self, Cx* cx, Theme* t, sz modified_count) @private {
	sz idx = find_tab_by_id(self, self.pending_tab);
	String path = idx >= 0 ? self.tabs[idx].path : "";
	String title = string::tformat("Save changes to %s?", file_name(path));
	String body = self.pending == CLOSE_WINDOW && modified_count > 1 ? string::tformat(
		"Your changes will be lost if you don't save them. (%d unsaved files)",
		modified_count
	)
		: "Your changes will be lost if you don't save them.";
	kit::confirm_dialog(
		cx,
		{
			.title = title,
			.message = body,
			.confirm = "Save",
			.cancel = "Cancel",
			.discard = "Don't Save",
			.on_confirm = cx.on_click(&Workspace.confirm_save),
			.on_cancel = cx.on_click(&Workspace.cancel_pending),
			.on_discard = cx.on_click(&Workspace.confirm_discard),
		}
	);
}

fn void workspace_buffer_changed(void* data, rope::Buffer* buffer, rope::Change change) @private {
	TabSyntax* state = data;
	if (!state) return;
	state.tree.apply_edit(change);
	state.lsp_dirty = true;
}

fn void workspace_editor_highlight(void* data, Theme* theme, sz row, String line, List{TextRun}* runs) @private {
	TabSyntax* state = data;
	if (!state || !state.engine || !state.buffer) return;
	if (state.tree.language != PLAIN) {
		if (state.tree.dirty) {
			@pool() {
				state.tree.reparse(state.engine, state.buffer.text.to_string(tmem));
			};
		}
		syntax::SyntaxPalette palette = state.settings ? state.settings.syntax_palette(theme) : syntax_palette(theme);
		state.tree.highlight_line(state.engine, &state.buffer.text, row, &palette, runs);
	}
	overlay_selection_occurrence_runs(state, theme, row, line, runs);
	overlay_bracket_runs(state, theme, row, line, runs);
	overlay_find_runs(state.find, theme, line, runs);
	overlay_diagnostic_runs(&state.diagnostics, theme, row, line, runs);
}
