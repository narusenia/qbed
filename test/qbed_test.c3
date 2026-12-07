module qbed_test;
import qbed, qbui, qbui::kit, qbui::entity, std::os::env, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro void @step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 800, 600, tmem, &app.fonts);
	};
}

macro WorkspaceHandle @open_workspace(App* app, String path = "", String text = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.editor;
	app.set_focus(ed.index, ed.generation);
	@step(app);
	return ws;
}

macro void press(App* app, Key key, Modifiers mods = { }) {
	app.key({ .kind = KEY_DOWN, .key = key, .mods = mods });
	app.key({ .kind = KEY_UP, .key = key, .mods = mods });
	@step(app);
}

macro void press_primary(App* app, char ch, bool shift = false) {
	press(app, (Key)ch, { .cmd = env::DARWIN, .ctrl = !env::DARWIN, .shift = shift });
}

macro void type_text(App* app, String s) {
	app.text({ .kind = TEXT, .text = s });
	@step(app);
}

fn Element* find_text_element(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_text_element(c, target);
		if (found) return found;
	}
	return null;
}

fn void click_label(App* app, String label) {
	Element* found = find_text_element(app.root_tree(), label);
	test::@check(found != null, "element with label %s not found", label);
	float x = found.rect.x + found.rect.w / 2;
	float y = found.rect.y + found.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = x, .y = y, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = x, .y = y, .button = qbui::LEFT_BUTTON });
	@step(app);
}

module qbed_test @test;
import qbed, qbui, qbui::kit, qbui::entity, std::io::file, std::io::path, std::time;

fn void path_and_title_helpers_format_names_and_directories() {
	test::eq(qbed::file_name(""), "untitled");
	test::eq(qbed::file_name("main.c3"), "main.c3");
	test::eq(qbed::file_name("src/main.c3"), "main.c3");
	test::eq(qbed::file_name("C:\\work\\main.c3"), "main.c3");
	test::eq(qbed::directory_of("main.c3"), "");
	test::eq(qbed::directory_of("src/main.c3"), "src");
	test::eq(qbed::directory_of("/main.c3"), "/");
	@pool() {
		test::eq(qbed::window_title("", tmem), "untitled — qbed");
		test::eq(qbed::window_title("src/main.c3", tmem), "main.c3 — qbed");
	};
}

fn void caret_position_counts_lines_and_utf8_columns() {
	kit::Editor e = kit::editor("ab\n\u3042\u3044\u3046\nz");
	defer e.free();
	qbed::CaretPosition start = qbed::caret_position(&e);
	test::eq(start.line, 1);
	test::eq(start.column, 1);

	// line 2 starts at byte 3; two 3-byte Japanese characters end at byte 9
	e.set_caret(9);
	qbed::CaretPosition mid = qbed::caret_position(&e);
	test::eq(mid.line, 2);
	test::eq(mid.column, 3);
}

fn void editing_sets_modified_title_and_close_guard_and_undo_clears_them() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "src/main.c3", text: "hello");

	test::eq(app.window.title, "main.c3 — qbed");
	test::@check(!app.window.edited);
	test::@check(app.window.close_guard.deliver == null);

	type_text(&app, "!");
	test::@check(ws.get(&app)!!.editor.get(&app)!!.modified());
	test::@check(app.window.edited);
	test::@check(app.window.close_guard.deliver != null);

	press_primary(&app, 'z');
	test::@check(!ws.get(&app)!!.editor.get(&app)!!.modified());
	test::@check(!app.window.edited);
	test::@check(app.window.close_guard.deliver == null);
}

fn void primary_s_saves_the_file_and_clears_modified_state() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step1_save_test.txt")!!;
		String file_path = tmp;
		file::save(file_path, "before\n")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "before\n");
		type_text(&app, "after ");
		test::@check(app.window.edited);

		press_primary(&app, 's');
		test::@check(!ws.get(&app)!!.editor.get(&app)!!.modified());
		test::@check(!app.window.edited);
		test::eq(ws.get(&app)!!.status, "Saved");
		test::eq((String)file::load_temp(file_path)!!, "after before\n");

		// editing again clears the transient status message
		type_text(&app, "!");
		test::eq(ws.get(&app)!!.status, "");
	};
}

fn void closing_an_unmodified_window_closes_immediately() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "clean");

	press_primary(&app, 'w');
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
	test::@check(app.window.close_asked);
}

fn void closing_with_unsaved_changes_asks_blocks_typing_and_cancels_on_escape() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "abc");
	type_text(&app, "X");
	test::@check(app.window.close_guard.deliver != null);

	// shortcut: qbui gap No public close request for headless tests, remove when qbui has it
	app.queue(app.window.close_guard);
	@step(&app);
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE);
	test::@check(!app.window.close_asked);
	test::@check(find_text_element(app.root_tree(), "Save changes to notes.txt?") != null);

	// typing while the dialog is open must not leak into the editor behind it
	type_text(&app, "LEAK");
	@pool() {
		test::eq(ws.get(&app)!!.editor.get(&app)!!.text(tmem), "Xabc");
	};

	press(&app, ESCAPE);
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
	test::@check(!app.window.close_asked);

	// focus returned to the editor after cancelling
	type_text(&app, "Y");
	@pool() {
		test::eq(ws.get(&app)!!.editor.get(&app)!!.text(tmem), "XYabc");
	};
}

fn void close_dialog_save_writes_file_and_closes_window() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step1_close_save.txt")!!;
		String file_path = tmp;
		file::save(file_path, "orig")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "orig");
		type_text(&app, "new ");
		// shortcut: qbui gap No public close request for headless tests, remove when qbui has it
		app.queue(app.window.close_guard);
		@step(&app);

		click_label(&app, "Save");
		test::@check(app.window.close_asked);
		test::@check(!ws.get(&app)!!.editor.get(&app)!!.modified());
		test::eq((String)file::load_temp(file_path)!!, "new orig");
	};
}

fn void close_dialog_discard_closes_without_saving() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step1_close_discard.txt")!!;
		String file_path = tmp;
		file::save(file_path, "keep")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "keep");
		type_text(&app, "drop ");
		// shortcut: qbui gap No public close request for headless tests, remove when qbui has it
		app.queue(app.window.close_guard);
		@step(&app);

		click_label(&app, "Don't Save");
		test::@check(app.window.close_asked);
		test::eq((String)file::load_temp(file_path)!!, "keep");
	};
}

fn void switching_theme_updates_editor_look_in_the_same_frame() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, text: "code");
	kit::Editor* e = ws.get(&app)!!.editor.get(&app)!!;
	test::eq(e.look.box.bg, qbed::DARK_THEME.background);
	test::eq(e.look.caret, qbed::DARK_THEME.primary);

	app.set_theme(qbed::LIGHT_THEME, (Duration)0);
	@step(&app);
	test::eq(e.look.box.bg, qbed::LIGHT_THEME.background);
	test::eq(e.look.caret, qbed::LIGHT_THEME.primary);
}

fn void open_file_replaces_buffer_and_reports_missing_files() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step1_open_test.txt")!!;
		String file_path = tmp;
		file::save(file_path, "from disk\n")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, text: "initial");
		Cx cx = { .app = &app, .entity = ws.index };
		test::@check(ws.get(&app)!!.open_file(&cx, file_path));
		@step(&app);
		test::eq(ws.get(&app)!!.path, file_path);
		test::eq(app.window.title, "qbed_step1_open_test.txt — qbed");
		test::eq(ws.get(&app)!!.editor.get(&app)!!.text(tmem), "from disk\n");
		test::@check(!ws.get(&app)!!.editor.get(&app)!!.modified());

		path::Path missing = dir.tappend("qbed_step1_does_not_exist_999.txt")!!;
		test::@check(!ws.get(&app)!!.open_file(&cx, missing));
		test::@check(ws.get(&app)!!.status_error);
		test::eq(ws.get(&app)!!.path, file_path); // failed open keeps current file
	};
}

fn void cli_loader_reads_file_handles_empty_args_and_rejects_directories() {
	@pool() {
		qbed::InitialFile empty = qbed::load_initial_file(tmem, { "qbed" })!!;
		test::eq(empty.path, "");
		test::eq(empty.text, "");

		path::Path dir = path::temp_directory(tmem)!!;
		test::eq(@catch(qbed::load_initial_file(tmem, { "qbed", dir })), qbed::IS_DIRECTORY);

		path::Path tmp = dir.tappend("qbed_step1_cli_test.c3")!!;
		String file_path = tmp;
		file::save(file_path, "module sample;\n")!!;
		defer (void)file::delete(file_path);

		qbed::InitialFile loaded = qbed::load_initial_file(tmem, { "qbed", file_path })!!;
		test::eq(loaded.path, file_path);
		test::eq(loaded.text, "module sample;\n");

		path::Path missing = dir.tappend("qbed_step1_cli_missing_999.c3")!!;
		test::@check(@catch(qbed::load_initial_file(tmem, { "qbed", missing })) != (fault) { });
	};
}

fn void loading_editor_font_succeeds_or_falls_back_cleanly() {
	App app;
	app.init(mem);
	defer app.free();
	FontId id = qbed::load_editor_font(&app);
	test::@check(id == 0 || app.fonts.loaded);
}
