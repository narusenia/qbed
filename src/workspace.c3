// The single-file workspace view: editor, file open/save, menus, status bar and close confirmation.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::entity, rope, std::io::file;

<* What was waiting on the user's answer to the unsaved-changes dialog. *>
enum PendingAction {
	NONE,
	CLOSE, // close the window after saving or discarding
	OPEN, // open the file picker after saving or discarding
}

<* One-based line and character column of a caret in the editor. *>
struct CaretPosition {
	sz line;
	sz column;
}

<* The main view of a qbed window: one file in the kit's Editor, menus, status bar and close guard. *>
struct Workspace {
	entity::Handle{kit::Editor} editor;
	entity::Handle{kit::MenuBar} bar;
	String path; // heap path of the open file; empty when untitled
	String status; // heap transient message for the status bar; empty when none
	bool status_error; // true when `status` describes a failure
	PendingAction pending; // non-NONE while the unsaved-changes dialog is showing
	bool follows_system_theme; // true until the user picks light or dark explicitly
}

<*
 Create a workspace entity with its editor and menu bar in `app`, holding `text` from `path` (empty for untitled).
 Creates `Workspace` before `Editor` so `Workspace.render` updates `Editor.look` before `Editor.render` runs on theme
 changes.
*>
fn entity::Handle{Workspace} create_workspace(App* app, FontId font = 0, String path = "", String text = "") {
	// shortcut: qbui gap Editor.look cannot follow theme changes, remove when qbui has it
	entity::Handle{Workspace} handle = entity::create(app, (Workspace) { .follows_system_theme = true });
	kit::Editor code = kit::editor(text, font, EDITOR_FONT_SIZE);
	code.look = editor_look(&app.theme);
	code.completion_look = completion_look(&app.theme);
	code.complete_words = true;

	Workspace* ws = handle.get(app)!!;
	ws.editor = entity::create(app, code);
	ws.bar = entity::create(app, kit::menu_bar());
	if (path.len) ws.set_path(path);
	return handle;
}

<* Free the workspace's owned strings. *>
fn void Workspace.free(&self) {
	if (self.path.ptr) self.path.free(mem);
	if (self.status.ptr) self.status.free(mem);
}

<* The file name of `path`, or "untitled" when `path` is empty. *>
fn String file_name(String path) {
	if (!path.len) return "untitled";
	foreach_r (i, c : path) {
		if (c == '/' || c == '\\') return path[i + 1..];
	}
	return path;
}

<* The parent directory of `path`, or empty when `path` has no directory separator. *>
fn String directory_of(String path) {
	foreach_r (i, c : path) {
		if (c == '/' || c == '\\') return i > 0 ? path[:i] : path[:1];
	}
	return "";
}

<* Window title for `path`, allocated in `allocator`. *>
fn String window_title(String path, Allocator allocator) {
	return string::format(allocator, "%s — qbed", file_name(path));
}

<* One-based line and UTF-8 character column of `editor`'s primary caret. *>
fn CaretPosition caret_position(kit::Editor* editor) {
	if (!editor.selections.len()) return { 1, 1 };
	rope::Rope* r = &editor.buffer.text;
	sz caret = editor.selections[editor.primary].caret;
	sz line = r.line_of(caret);
	sz start = r.line_start(line);
	sz col = 1;
	for (sz i = start; i < caret; i++) {
		if ((r.byte_at(i) & 0xC0) != 0x80) col++;
	}
	return { line + 1, col };
}

<* Replace the open file path with a heap copy of `path`. *>
fn void Workspace.set_path(&self, String path) {
	if (self.path.ptr == path.ptr && self.path.len == path.len) return;
	String copy = path.len ? path.copy(mem) : (String) { };
	if (self.path.ptr) self.path.free(mem);
	self.path = copy;
}

<* Replace the status bar message with a heap copy of `message`. *>
fn void Workspace.set_status(&self, String message, bool is_error = false) {
	if (self.status.ptr == message.ptr && self.status.len == message.len) {
		self.status_error = is_error;
		return;
	}
	String copy = message.len ? message.copy(mem) : (String) { };
	if (self.status.ptr) self.status.free(mem);
	self.status = copy;
	self.status_error = is_error;
}

<* Load `path` from disk into the editor, replacing its contents and undo history; false on error. *>
fn bool Workspace.open_file(&self, Cx* cx, String path) {
	@pool() {
		char[]? data = file::load_temp(path);
		if (catch err = data) {
			logging::error("cannot read %s: %s", path, err);
			self.set_status(string::tformat("Cannot read %s: %s", file_name(path), err), is_error: true);
			return false;
		}
		self.editor.get(cx)!!.set_text((String)data);
		self.set_path(path);
		self.set_status("");
		logging::info("opened %s", path);
	};
	(void)self.editor.notify(cx);
	cx.focus(self.editor);
	return true;
}

<* Write the editor's text to `path` and mark the buffer saved; false on error. *>
fn bool Workspace.save_to(&self, Cx* cx, String path) {
	kit::Editor* e = self.editor.get(cx)!!;
	@pool() {
		if (catch err = file::save(path, e.text(tmem))) {
			logging::error("cannot write %s: %s", path, err);
			self.set_status(string::tformat("Cannot write %s: %s", file_name(path), err), is_error: true);
			return false;
		}
	};
	self.set_path(path);
	e.mark_saved();
	(void)self.editor.notify(cx);
	self.set_status("Saved");
	logging::info("saved %s", self.path);
	return true;
}

<* Save to the current path, or ask for one when `ask` is true or the file is untitled; false if nothing was written. *>
fn bool Workspace.write(&self, Cx* cx, bool ask) {
	if (!ask && self.path.len) return self.save_to(cx, self.path);
	@pool() {
		String[] paths = cx.choose_files(
			{
				.kind = SAVE,
				.title = "Save",
				.directory = directory_of(self.path),
				.name = file_name(self.path),
			},
			tmem
		);
		if (!paths.len) return false;
		return self.save_to(cx, paths[0]);
	};
}

<* Open a file from the system dialog, asking first if the current file has unsaved changes. *>
fn void Workspace.open(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.editor.get(cx)!!.modified()) {
		begin_confirmation(self, cx, OPEN);
		return;
	}
	choose_and_open(self, cx);
}

<* Save the current file, prompting for a path when untitled. *>
fn void Workspace.save(&self, Cx* cx) {
	if (self.pending != NONE) return;
	(void)self.write(cx, false);
}

<* Save the current file under a path chosen from the save dialog. *>
fn void Workspace.save_as(&self, Cx* cx) {
	if (self.pending != NONE) return;
	(void)self.write(cx, true);
}

<* Close the window, or ask first if the current file has unsaved changes. *>
fn void Workspace.request_close(&self, Cx* cx) {
	if (self.editor.get(cx)!!.modified()) {
		begin_confirmation(self, cx, CLOSE);
		return;
	}
	cx.close_window();
}

<* Close guard callback: ask before closing when there are unsaved changes. *>
fn void Workspace.ask_close(&self, Cx* cx) => begin_confirmation(self, cx, CLOSE);

<* Save changes and continue the pending close or open action. *>
fn void Workspace.confirm_save(&self, Cx* cx) {
	if (!self.write(cx, false)) return;
	PendingAction action = self.pending;
	self.pending = NONE;
	finish_pending(self, cx, action);
}

<* Discard unsaved changes and continue the pending close or open action. *>
fn void Workspace.confirm_discard(&self, Cx* cx) {
	PendingAction action = self.pending;
	self.pending = NONE;
	finish_pending(self, cx, action);
}

<* Dismiss the unsaved-changes dialog and return focus to the editor. *>
fn void Workspace.cancel_pending(&self, Cx* cx) {
	self.pending = NONE;
	cx.focus(self.editor);
}

<* Forward an editor editing action from a menu item to the code editor. *>
fn void Workspace.edit(&self, Cx* cx, kit::EditorAction action) {
	if (self.pending != NONE) return;
	self.editor.@change(cx ; kit::Editor* e) {
		e.act(cx, action);
	};
}

<* Toggle line wrapping in the editor. *>
fn void Workspace.toggle_wrap(&self, Cx* cx) {
	self.editor.@change(cx ; kit::Editor* e) {
		e.wrap = !e.wrap;
	};
}

<* Switch to qbed's dark theme. *>
fn void Workspace.use_dark_theme(&self, Cx* cx) {
	self.follows_system_theme = false;
	cx.app.set_theme(DARK_THEME);
}

<* Switch to qbed's light theme. *>
fn void Workspace.use_light_theme(&self, Cx* cx) {
	self.follows_system_theme = false;
	cx.app.set_theme(LIGHT_THEME);
}

<* Toggle between qbed's dark and light themes. *>
fn void Workspace.toggle_theme(&self, Cx* cx) {
	self.follows_system_theme = false;
	cx.app.set_theme(cx.theme().dark ? LIGHT_THEME : DARK_THEME);
}

<* Follow the operating system's light or dark appearance with qbed's themes. *>
fn void Workspace.follow_system_theme(&self, Cx* cx) {
	self.follows_system_theme = true;
	cx.app.follow_system_theme(LIGHT_THEME, DARK_THEME);
}

<* Clear any transient status message once the user edits the buffer. *>
fn void Workspace.editor_changed(&self, Cx* cx) {
	if (!self.status.len) return cx.skip_render();
	self.set_status("");
}

<* Open the editor context menu at the pointer. *>
fn void Workspace.context_menu(&self, Cx* cx) {
	if (self.pending != NONE) return;
	cx.show_menu(
		{
			{ .label = "Cut", .on = cx.on_click(&Workspace.edit, kit::EditorAction.CUT) },
			{ .label = "Copy", .on = cx.on_click(&Workspace.edit, kit::EditorAction.COPY) },
			{ .label = "Paste", .on = cx.on_click(&Workspace.edit, kit::EditorAction.PASTE) },
			{ },
			{ .label = "Select All", .on = cx.on_click(&Workspace.edit, kit::EditorAction.SELECT_ALL) },
		}
	);
}

<* Render the workspace: menus, code editor, status bar and any unsaved-changes dialog. *>
fn void Workspace.render(&self, Cx* cx) {
	Theme* t = cx.theme();
	kit::Editor* e = self.editor.get(cx)!!;
	// shortcut: qbui gap Editor.look cannot follow theme changes, remove when qbui has it
	e.look = editor_look(t);
	e.completion_look = completion_look(t);

	bool modified = e.modified();
	if (!modified && self.pending != NONE) self.pending = NONE;
	cx.set_title(window_title(self.path, tmem));
	cx.set_edited(modified);
	cx.guard_close(modified ? cx.on_click(&Workspace.ask_close) : (On) { });

	set_menus(self, cx, e, t);
	kit::on_change(cx, self.editor, cx.on_click(&Workspace.editor_changed));

	cx.@div({ .flex = COLUMN, .grow = 1, .bg = t.background }) {
		cx.view(self.bar);
		cx.@div({ .flex = COLUMN, .grow = 1 }, cx.on_right_click(&Workspace.context_menu)) {
			cx.view(self.editor);
		};
		render_status_bar(self, cx, e, t, modified);
		if (self.pending != NONE && modified) render_unsaved_dialog(self, cx, t);
	};
}

fn void begin_confirmation(Workspace* self, Cx* cx, PendingAction action) @private {
	self.pending = action;
	// shortcut: qbui gap Modal dialogs leak keys and text to views behind them, remove when qbui has it
	cx.blur();
}

fn void finish_pending(Workspace* self, Cx* cx, PendingAction action) @private {
	switch (action) {
		case CLOSE: cx.close_window();
		case OPEN: choose_and_open(self, cx);
		default: cx.focus(self.editor);
	}
}

fn void choose_and_open(Workspace* self, Cx* cx) @private {
	@pool() {
		String[] paths = cx.choose_files({ .title = "Open", .directory = directory_of(self.path) }, tmem);
		if (!paths.len) return;
		(void)self.open_file(cx, paths[0]);
	};
}

fn void set_menus(Workspace* self, Cx* cx, kit::Editor* e, Theme* t) @private {
	bool modal = self.pending != NONE;
	MenuItem[] file = {
		{ .label = "Open…", .keys = "primary+o", .on = cx.on_click(&Workspace.open), .disabled = modal },
		{ .label = "Save", .keys = "primary+s", .on = cx.on_click(&Workspace.save), .disabled = modal },
		{ .label = "Save As…", .keys = "primary+shift+s", .on = cx.on_click(&Workspace.save_as), .disabled = modal },
		{ },
		{
			.label = "Close Window",
			.keys = "primary+w",
			.on = cx.on_click(&Workspace.request_close),
			.disabled = modal,
		},
	};
	MenuItem[] edit = {
		{
			.label = "Undo",
			.keys = "primary+z",
			.on = cx.on_click(&Workspace.edit, kit::EditorAction.UNDO),
			.disabled = modal,
		},
		{
			.label = "Redo",
			.keys = "primary+shift+z",
			.on = cx.on_click(&Workspace.edit, kit::EditorAction.REDO),
			.disabled = modal,
		},
		{ },
		{
			.label = "Cut",
			.keys = "primary+x",
			.on = cx.on_click(&Workspace.edit, kit::EditorAction.CUT),
			.disabled = modal,
		},
		{
			.label = "Copy",
			.keys = "primary+c",
			.on = cx.on_click(&Workspace.edit, kit::EditorAction.COPY),
			.disabled = modal,
		},
		{
			.label = "Paste",
			.keys = "primary+v",
			.on = cx.on_click(&Workspace.edit, kit::EditorAction.PASTE),
			.disabled = modal,
		},
		{
			.label = "Select All",
			.keys = "primary+a",
			.on = cx.on_click(&Workspace.edit, kit::EditorAction.SELECT_ALL),
			.disabled = modal,
		},
	};
	MenuItem[] view = {
		{ .label = "Wrap Lines", .on = cx.on_click(&Workspace.toggle_wrap), .checked = e.wrap },
		{ },
		{
			.label = "Dark Theme",
			.on = cx.on_click(&Workspace.use_dark_theme),
			.checked = !self.follows_system_theme && t.dark,
		},
		{
			.label = "Light Theme",
			.on = cx.on_click(&Workspace.use_light_theme),
			.checked = !self.follows_system_theme && !t.dark,
		},
		{
			.label = "Follow System Theme",
			.on = cx.on_click(&Workspace.follow_system_theme),
			.checked = self.follows_system_theme,
		},
	};
	cx.set_menu_bar(
		{
			{ .label = "File", .items = file },
			{ .label = "Edit", .items = edit },
			{ .label = "View", .items = view },
		}
	);
}

fn void render_status_bar(Workspace* self, Cx* cx, kit::Editor* e, Theme* t, bool modified) @private {
	CaretPosition pos = caret_position(e);
	Style pill = {
		.px = t.space * 1.5f,
		.py = t.space / 2,
		.rounded = t.radius.sm,
		.hover = { .bg = t.hover },
		.cursor = POINTER,
	};

	cx.box({ .h = 1, .bg = t.border });
	cx.@div({ .flex = ROW, .align = CENTER, .h = 26, .px = t.space * 3, .gap = t.space * 3, .bg = t.surface }) {
		cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2, .grow = 1 }) {
			if (modified) cx.box({ .w = 6, .h = 6, .rounded = 3, .bg = t.primary });
			cx.text(
				self.path.len ? self.path : "untitled",
				{ .color = t.text, .font_size = t.font_size.sm, .ellipsis = true }
			);
			if (self.status.len) {
				cx.text(
					self.status,
					{
						.color = self.status_error ? t.danger : t.muted,
						.font_size = t.font_size.sm,
						.nowrap = true,
					}
				);
			}
		};
		cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2 }) {
			if (e.selections.len() > 1) {
				cx.textf(
					"Ln %d, Col %d (%d carets)",
					pos.line,
					pos.column,
					e.selections.len(),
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
			cx.@div(pill, cx.on_click(&Workspace.toggle_wrap)) {
				cx.text(e.wrap ? "Wrap" : "No Wrap", { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
			};
			cx.@div(pill, cx.on_click(&Workspace.toggle_theme)) {
				cx.text(t.dark ? "Dark" : "Light", { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
			};
		};
	};
}

fn void render_unsaved_dialog(Workspace* self, Cx* cx, Theme* t) @private {
	String title = string::tformat("Save changes to %s?", file_name(self.path));
	kit::@dialog(cx, title, cx.on_click(&Workspace.cancel_pending), width: 380) {
		cx.text("Your changes will be lost if you don't save them.", { .color = t.muted, .font_size = t.font_size.md });
		cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2, .pt = t.space }) {
			kit::button(cx, "Don't Save", cx.on_click(&Workspace.confirm_discard), DANGER);
			cx.box({ .grow = 1 });
			kit::button(cx, "Cancel", cx.on_click(&Workspace.cancel_pending), GHOST);
			kit::button(cx, "Save", cx.on_click(&Workspace.confirm_save), PRIMARY);
		};
	};
}
