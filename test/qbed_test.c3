module qbed_test;
import qbed, qbui, qbui::kit, qbui::entity, std::os::env, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro void @step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 1000, 640, tmem, &app.fonts);
	};
}

macro WorkspaceHandle @open_workspace(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.set_focus(ed.index, ed.generation);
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

fn Element* find_tab_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target && e.parent && e.parent.parent && e.parent.parent.on && e.parent.parent.on.middle_click) {
		return e;
	}
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_tab_text(c, target);
		if (found) return found;
	}
	return null;
}

fn Element* find_tree_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target && e.rect.x < 250 && e.rect.y >= kit::TITLE_BAR_HEIGHT + qbed::TAB_BAR_HEIGHT) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_tree_text(c, target);
		if (found) return found;
	}
	return null;
}

fn void click_element(App* app, Element* target, uint button = qbui::LEFT_BUTTON) {
	float x = target.rect.x + target.rect.w / 2;
	float y = target.rect.y + target.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = x, .y = y, .button = button, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = x, .y = y, .button = button });
	@step(app);
}

fn void click_label(App* app, String label) {
	Element* found = find_text_element(app.root_tree(), label);
	test::@check(found != null, "element with label %s not found", label);
	click_element(app, found);
}

fn void click_tab(App* app, String label) {
	Element* found = find_tab_text(app.root_tree(), label);
	test::@check(found != null, "tab with label %s not found", label);
	click_element(app, found);
}

fn void click_tab_close(App* app, String label) {
	Element* found = find_tab_text(app.root_tree(), label);
	test::@check(found != null, "tab with label %s not found", label);
	// the close button is the last child of the tab's content row
	Element* row = found.parent;
	test::@check(row != null, "tab row missing");
	Element* close_btn = null;
	for (Element* c = row.first_child; c; c = c.next) close_btn = c;
	test::@check(close_btn != null, "tab close button missing");
	click_element(app, close_btn);
}

fn void click_tree_item(App* app, String label) {
	Element* found = find_tree_text(app.root_tree(), label);
	test::@check(found != null, "tree item %s not found", label);
	click_element(app, found);
}

module qbed_test @test;
import qbed, qbui, qbui::kit, qbui::entity, std::io::file, std::io::path, std::time;

fn void path_and_title_helpers_format_names_and_directories() {
	test::eq(qbed::file_name(""), "untitled");
	test::eq(qbed::file_name("/"), "/");
	test::eq(qbed::file_name("main.c3"), "main.c3");
	test::eq(qbed::file_name("src/main.c3"), "main.c3");
	test::eq(qbed::file_name("src/dir/"), "dir");
	test::eq(qbed::file_name("C:\\work\\main.c3"), "main.c3");
	test::eq(qbed::directory_of("main.c3"), "");
	test::eq(qbed::directory_of("src/main.c3"), "src");
	test::eq(qbed::directory_of("/main.c3"), "/");
	test::eq(qbed::display_path("/repo/src/main.c3", "/repo"), "src/main.c3");
	test::eq(qbed::display_path("/other/a.c3", "/repo"), "/other/a.c3");
	test::eq(qbed::display_path("", "/repo"), "untitled");
	test::@check(!qbed::is_binary_data("hello\nworld"));
	test::@check(qbed::is_binary_data({ 'a', 0, 'b' }));
	@pool() {
		test::eq(qbed::window_title("", tmem), "untitled — qbed");
		test::eq(qbed::window_title("src/main.c3", tmem), "main.c3 — qbed");
		test::eq(qbed::window_title("", tmem, "/work/myproj"), "myproj — qbed");
		test::eq(qbed::window_title("/work/myproj/src/main.c3", tmem, "/work/myproj"), "main.c3 — myproj — qbed");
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
	test::@check(ws.get(&app)!!.active_editor().get(&app)!!.modified());
	test::@check(app.window.edited);
	test::@check(app.window.close_guard.deliver != null);

	press_primary(&app, 'z');
	test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.modified());
	test::@check(!app.window.edited);
	test::@check(app.window.close_guard.deliver == null);
}

fn void primary_s_saves_the_file_and_clears_modified_state() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step2_save_test.txt")!!;
		String file_path = tmp;
		file::save(file_path, "before\n")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "before\n");
		type_text(&app, "after ");
		test::@check(app.window.edited);

		press_primary(&app, 's');
		test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.modified());
		test::@check(!app.window.edited);
		test::eq(ws.get(&app)!!.status, "Saved");
		test::eq((String)file::load_temp(file_path)!!, "after before\n");

		// editing again clears the transient status message
		type_text(&app, "!");
		test::eq(ws.get(&app)!!.status, "");
	};
}

fn void closing_an_unmodified_tab_and_empty_window_works_immediately() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "clean");

	// primary+w closes the active tab
	press_primary(&app, 'w');
	test::eq(ws.get(&app)!!.tabs.len(), 0);
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
	test::@check(!app.window.close_asked);

	// primary+w with no open tabs closes the window
	press_primary(&app, 'w');
	test::@check(app.window.close_asked);
}

fn void closing_with_unsaved_changes_asks_blocks_typing_and_cancels_on_escape() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "abc");
	type_text(&app, "X");
	test::@check(app.window.close_guard.deliver != null);

	app.request_close();
	@step(&app);
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_WINDOW);
	test::@check(!app.window.close_asked);
	test::@check(find_text_element(app.root_tree(), "Save changes to notes.txt?") != null);

	// typing while the dialog is open must not leak into the editor behind it
	type_text(&app, "LEAK");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "Xabc");
	};

	press(&app, ESCAPE);
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
	test::@check(!app.window.close_asked);

	// focus stays on the editor after cancelling
	type_text(&app, "Y");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "XYabc");
	};
}

fn void close_dialog_save_writes_file_and_closes_window() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step2_close_save.txt")!!;
		String file_path = tmp;
		file::save(file_path, "orig")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "orig");
		type_text(&app, "new ");
		app.request_close();
		@step(&app);

		click_label(&app, "Save");
		test::@check(app.window.close_asked);
		test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.modified());
		test::eq((String)file::load_temp(file_path)!!, "new orig");
	};
}

fn void close_dialog_discard_closes_without_saving() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step2_close_discard.txt")!!;
		String file_path = tmp;
		file::save(file_path, "keep")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "keep");
		type_text(&app, "drop ");
		app.request_close();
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
	kit::Editor* e = ws.get(&app)!!.active_editor().get(&app)!!;
	test::eq(e.look.box.bg, qbed::DARK_THEME.background);
	test::eq(e.look.caret, qbed::DARK_THEME.primary);

	app.set_theme(qbed::LIGHT_THEME, (Duration)0);
	@step(&app);
	test::eq(e.look.box.bg, qbed::LIGHT_THEME.background);
	test::eq(e.look.caret, qbed::LIGHT_THEME.primary);
}

fn void open_file_reuses_empty_tab_deduplicates_and_reports_errors() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path a = dir.tappend("qbed_step2_open_a.txt")!!;
		path::Path b = dir.tappend("qbed_step2_open_b.txt")!!;
		path::Path bin = dir.tappend("qbed_step2_open_bin.dat")!!;
		file::save(a, "alpha\n")!!;
		file::save(b, "beta\n")!!;
		file::save(bin, { 0x7f, 'E', 'L', 'F', 0, 1 })!!;
		defer (void)file::delete(a);
		defer (void)file::delete(b);
		defer (void)file::delete(bin);

		// starts with an empty untitled tab, which open_file reuses
		WorkspaceHandle ws = @open_workspace(&app);
		Cx cx = { .app = &app, .entity = ws.index };
		test::@check(ws.get(&app)!!.open_file(&cx, a));
		@step(&app);
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active_path(), (String)a);
		test::eq(app.window.title, "qbed_step2_open_a.txt — qbed");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "alpha\n");

		// opening a second file creates a second tab
		test::@check(ws.get(&app)!!.open_file(&cx, b));
		@step(&app);
		test::eq(ws.get(&app)!!.tabs.len(), 2);
		test::eq(ws.get(&app)!!.active, 1);
		test::eq(ws.get(&app)!!.active_path(), (String)b);

		// re-opening the first file switches back without duplicating
		test::@check(ws.get(&app)!!.open_file(&cx, a));
		@step(&app);
		test::eq(ws.get(&app)!!.tabs.len(), 2);
		test::eq(ws.get(&app)!!.active, 0);

		// binary files are refused without adding a tab
		test::@check(!ws.get(&app)!!.open_file(&cx, bin));
		test::@check(ws.get(&app)!!.status_error);
		test::eq(ws.get(&app)!!.tabs.len(), 2);

		// missing files report an error and keep the active tab
		path::Path missing = dir.tappend("qbed_step2_does_not_exist_999.txt")!!;
		test::@check(!ws.get(&app)!!.open_file(&cx, missing));
		test::@check(ws.get(&app)!!.status_error);
		test::eq(ws.get(&app)!!.active_path(), (String)a);
	};
}

fn void cli_loader_handles_empty_args_directories_and_files() {
	@pool() {
		qbed::StartupTarget empty = qbed::load_startup_target(tmem, { "qbed" })!!;
		test::eq(empty.root_dir, "");
		test::eq(empty.path, "");
		test::eq(empty.text, "");

		path::Path dir = path::temp_directory(tmem)!!;
		qbed::StartupTarget folder = qbed::load_startup_target(tmem, { "qbed", dir })!!;
		test::eq(folder.root_dir, (String)dir);
		test::eq(folder.path, "");

		path::Path tmp = dir.tappend("qbed_step2_cli_test.c3")!!;
		String file_path = tmp;
		file::save(file_path, "module sample;\n")!!;
		defer (void)file::delete(file_path);

		qbed::StartupTarget loaded = qbed::load_startup_target(tmem, { "qbed", file_path })!!;
		test::eq(loaded.root_dir, "");
		test::eq(loaded.path, file_path);
		test::eq(loaded.text, "module sample;\n");

		path::Path missing = dir.tappend("qbed_step2_cli_missing_999.c3")!!;
		test::@check(@catch(qbed::load_startup_target(tmem, { "qbed", missing })) != (fault) { });
	};
}

fn void loading_editor_font_succeeds_or_falls_back_cleanly() {
	App app;
	app.init(mem);
	defer app.free();
	FontId id = qbed::load_editor_font(&app);
	test::@check(id == 0 || app.fonts.loaded);
}

fn void workspace_folder_opens_sidebar_folds_tree_and_moves_between_tabs() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_workspace_dir")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		file::save(root.tappend("README.md")!!, "# demo\n")!!;
		file::save(root.tappend("src", "a.c3")!!, "fn void a() {}\n")!!;
		file::save(root.tappend("src", "b.c3")!!, "fn void b() {}\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app, root_dir: root);

		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
		test::eq(ws.get(&app)!!.tabs.len(), 0);
		test::eq(app.window.title, "qbed_step2_workspace_dir — qbed");

		// open README.md from the tree
		click_tree_item(&app, "README.md");
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active, 0);
		test::eq(app.window.title, "README.md — qbed_step2_workspace_dir — qbed");

		// unfold src and open both a.c3 and b.c3
		click_tree_item(&app, "src");
		test::eq(ws.get(&app)!!.tree.get(&app)!!.rows.len(), 4);
		click_tree_item(&app, "a.c3");
		click_tree_item(&app, "b.c3");
		test::eq(ws.get(&app)!!.tabs.len(), 3);
		test::eq(ws.get(&app)!!.active, 2);
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "fn void b() {}\n");

		// switch to a.c3 by clicking its tab and edit it
		Element* a_tab = find_tab_text(app.root_tree(), "a.c3");
		test::@check(
			a_tab != null && a_tab.parent != null && a_tab.parent.first_child.icon != null,
			"document tab should show a file icon"
		);
		click_tab(&app, "a.c3");
		test::eq(ws.get(&app)!!.active, 1);
		type_text(&app, "// edited\n");
		test::@check(ws.get(&app)!!.tabs[1].editor.get(&app)!!.modified());
		test::@check(!ws.get(&app)!!.tabs[2].editor.get(&app)!!.modified());
		test::@check(app.window.edited);

		// switch to b.c3 and verify edits stayed isolated to a.c3
		click_tab(&app, "b.c3");
		test::eq(ws.get(&app)!!.active, 2);
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "fn void b() {}\n");
		test::eq(ws.get(&app)!!.tabs[1].editor.get(&app)!!.text(tmem), "// edited\nfn void a() {}\n");

		// fold src back up
		click_tree_item(&app, "src");
		test::eq(ws.get(&app)!!.tree.get(&app)!!.rows.len(), 2);
	};
}

fn void tab_close_button_closes_clean_tab_and_confirms_modified_tab() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_tab_close")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path one = root.tappend("one.c3")!!;
		path::Path two = root.tappend("two.c3")!!;
		file::save(one, "one")!!;
		file::save(two, "two")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app, root_dir: root);
		click_tree_item(&app, "one.c3");
		click_tree_item(&app, "two.c3");
		test::eq(ws.get(&app)!!.tabs.len(), 2);

		// modify two.c3
		type_text(&app, "!");
		test::@check(ws.get(&app)!!.tabs[1].editor.get(&app)!!.modified());

		// close clean tab one.c3 via its close button
		click_tab_close(&app, "one.c3");
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active, 0);
		test::eq(ws.get(&app)!!.active_path(), (String)two);

		// close modified tab two.c3 via its close button -> asks first
		click_tab_close(&app, "two.c3");
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_TAB);
		test::@check(find_text_element(app.root_tree(), "Save changes to two.c3?") != null);

		// cancel returns focus to editor and keeps tab open
		press(&app, ESCAPE);
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		type_text(&app, "?");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "!?two");

		// close again and discard
		click_tab_close(&app, "two.c3");
		click_label(&app, "Don't Save");
		test::eq(ws.get(&app)!!.tabs.len(), 0);
		test::eq(ws.get(&app)!!.active, -1);
		test::@check(!app.window.edited);
		test::eq((String)file::load_temp(two)!!, "two");
	};
}

fn void closing_window_with_multiple_modified_tabs_prompts_for_each() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_multi_close")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path first = root.tappend("first.c3")!!;
		path::Path second = root.tappend("second.c3")!!;
		file::save(first, "one")!!;
		file::save(second, "two")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app, root_dir: root);
		click_tree_item(&app, "first.c3");
		type_text(&app, "1:");
		click_tree_item(&app, "second.c3");
		type_text(&app, "2:");

		app.request_close();
		@step(&app);
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_WINDOW);
		test::@check(find_text_element(app.root_tree(), "Save changes to first.c3?") != null);
		test::@check(!app.window.close_asked);

		// save first.c3 -> advances to second.c3 without closing yet
		click_label(&app, "Save");
		test::@check(!app.window.close_asked);
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_WINDOW);
		test::@check(find_text_element(app.root_tree(), "Save changes to second.c3?") != null);

		// discard second.c3 -> closes window
		click_label(&app, "Don't Save");
		test::@check(app.window.close_asked);
		test::eq((String)file::load_temp(first)!!, "1:one");
		test::eq((String)file::load_temp(second)!!, "two");
	};
}

fn void primary_b_toggles_sidebar_panel() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, text: "hello");
	entity::Handle{kit::Editor} ed = ws.get(&app)!!.active_editor();
	test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
	test::@check(app.focused(ed));

	press_primary(&app, 'b');
	test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
	test::@check(app.focused(ed));
	type_text(&app, "!");
	@pool() {
		test::eq(ed.get(&app)!!.text(tmem), "!hello");
	};

	press_primary(&app, 'b');
	test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
	test::@check(app.focused(ed));
}

fn void workspace_opens_qbed_repo_and_moves_between_source_files() {
	@pool() {
		qbed::StartupTarget target = qbed::load_startup_target(tmem, { "qbed", "." })!!;
		test::@check(target.root_dir.len > 0);
		test::eq(qbed::file_name(target.root_dir), "qbed");

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app, root_dir: target.root_dir);
		click_tree_item(&app, "src");
		click_tree_item(&app, "main.c3");
		click_tree_item(&app, "workspace.c3");

		test::eq(ws.get(&app)!!.tabs.len(), 2);
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "workspace.c3");
		test::@check(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem).contains("struct Workspace"));

		click_tab(&app, "main.c3");
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "main.c3");
		test::@check(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem).contains("load_startup_target"));
	};
}

fn void many_open_tabs_scroll_horizontally_in_tab_bar() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app);
	for (int i = 0; i < 14; i++) press_primary(&app, 'n');
	test::eq(ws.get(&app)!!.tabs.len(), 15);
	qbed::Workspace* w = ws.get(&app)!!;
	kit::Dock* d = w.dock.get(&app)!!;
	int group = d.panels[w.tabs[0].dock_panel].group;
	test::@check(d.nodes[group].scroll.max_x > 0);
}

fn void middle_clicking_a_tab_closes_it_and_duplicate_names_show_parent_hint() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_dup_tabs")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("alpha")!!, recursive: true)!!;
		path::mkdir(root.tappend("beta")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path a = root.tappend("alpha", "main.c3")!!;
		path::Path b = root.tappend("beta", "main.c3")!!;
		file::save(a, "module alpha;\n")!!;
		file::save(b, "module beta;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app, root_dir: root);
		Cx cx = { .app = &app, .entity = ws.index };
		test::@check(ws.get(&app)!!.open_file(&cx, a));
		test::@check(ws.get(&app)!!.open_file(&cx, b));
		@step(&app);

		// both tabs share basename "main.c3", so parent folder hints appear in the tab bar
		test::@check(find_tab_text(app.root_tree(), "alpha") != null);
		test::@check(find_tab_text(app.root_tree(), "beta") != null);

		// middle-click closes the tab under the pointer
		Element* tab_label = find_tab_text(app.root_tree(), "alpha");
		test::@check(tab_label != null);
		click_element(&app, tab_label, qbui::MIDDLE_BUTTON);
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active_path(), (String)b);
	};
}

fn void workspace_title_bar_shows_folder_and_file_and_open_folder_loads_sidebar() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_open_folder")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path note = root.tappend("note.txt")!!;
		file::save(note, "hello")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app);
		press_primary(&app, 'b');
		test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));

		// opening a folder reveals the Files panel and updates the custom title bar
		Cx cx = { .app = &app, .entity = ws.index };
		test::@check(ws.get(&app)!!.open_folder(&cx, root));
		@step(&app);
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
		test::eq(ws.get(&app)!!.root_dir, (String)root);
		test::eq(app.window_area(500, 16), WindowArea.DRAG);

		// clicking the file in the tree opens it and displays it in the title bar
		click_tree_item(&app, "note.txt");
		Element* bar_ws = find_text_element(app.root_tree(), "qbed_step2_open_folder");
		test::@check(bar_ws != null && bar_ws.rect.y < kit::TITLE_BAR_HEIGHT);
	};
}

fn void command_palette_lists_every_menu_command_with_its_shortcut() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "src/main.c3", text: "hello");

	sz menu_commands = app.menus.bar_entries.len();
	test::@check(menu_commands > 0);

	// Cmd/Ctrl+Shift+P opens the command palette listing every menu command and its shortcut
	press_primary(&app, 'p', shift: true);
	kit::CommandPalette* pal = ws.get(&app)!!.palette.get(&app)!!;
	test::@check(pal.open);
	test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.COMMANDS);
	test::eq(pal.items.len(), menu_commands);
	foreach (i, entry : app.menus.bar_entries) {
		test::eq(pal.items[i].shortcut, entry.item.keys);
	}

	// typing in the palette filters commands and does not leak into the editor behind it
	type_text(&app, "sidebar");
	test::eq(pal.filtered.len(), 1);
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "hello");
	};

	// pressing Cmd/Ctrl+Shift+P again toggles the command palette closed and restores editor focus
	press_primary(&app, 'p', shift: true);
	test::@check(!ws.get(&app)!!.palette.get(&app)!!.open);
	test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.NONE);
	type_text(&app, "!");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "!hello");
	};
}

fn void workspace_commands_can_be_run_from_the_command_palette() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!;
		path::Path tmp = dir.tappend("qbed_step3_palette_save.txt")!!;
		String file_path = tmp;
		file::save(file_path, "alpha")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "alpha");

		// View: Toggle Sidebar
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
		press_primary(&app, 'p', shift: true);
		type_text(&app, "toggle sidebar");
		press(&app, ENTER);
		test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));

		// View: Toggle Wrap Lines
		test::@check(ws.get(&app)!!.wrap);
		press_primary(&app, 'p', shift: true);
		type_text(&app, "wrap lines");
		press(&app, ENTER);
		test::@check(!ws.get(&app)!!.wrap);

		// View: Light Theme -> Dark Theme -> Follow System Theme
		press_primary(&app, 'p', shift: true);
		type_text(&app, "light theme");
		press(&app, ENTER);
		test::@check(!app.theme_to.dark);
		test::@check(!ws.get(&app)!!.follows_system_theme);

		press_primary(&app, 'p', shift: true);
		type_text(&app, "dark theme");
		press(&app, ENTER);
		test::@check(app.theme_to.dark);

		press_primary(&app, 'p', shift: true);
		type_text(&app, "follow system");
		press(&app, ENTER);
		test::@check(ws.get(&app)!!.follows_system_theme);

		// Edit commands run on the active editor after confirming in the palette
		type_text(&app, "beta ");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "beta alpha");
		press_primary(&app, 'p', shift: true);
		type_text(&app, "edit undo");
		press(&app, ENTER);
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "alpha");

		press_primary(&app, 'p', shift: true);
		type_text(&app, "edit redo");
		press(&app, ENTER);
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "beta alpha");

		press_primary(&app, 'p', shift: true);
		type_text(&app, "select all");
		press(&app, ENTER);
		press_primary(&app, 'p', shift: true);
		type_text(&app, "edit copy");
		press(&app, ENTER);
		press_primary(&app, 'p', shift: true);
		type_text(&app, "edit cut");
		press(&app, ENTER);
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "");
		press_primary(&app, 'p', shift: true);
		type_text(&app, "edit paste");
		press(&app, ENTER);
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "beta alpha");

		// File: Save writes to disk
		press_primary(&app, 'p', shift: true);
		type_text(&app, "file save");
		press(&app, ENTER);
		test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.modified());
		test::eq((String)file::load_temp(file_path)!!, "beta alpha");

		// File: Quick Open File switches directly into file search mode
		press_primary(&app, 'p', shift: true);
		type_text(&app, "quick open");
		press(&app, ENTER);
		test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);
		press(&app, ESCAPE);

		// File: New File and File: Close Tab
		press_primary(&app, 'p', shift: true);
		type_text(&app, "new file");
		press(&app, ENTER);
		test::eq(ws.get(&app)!!.tabs.len(), 2);

		press_primary(&app, 'p', shift: true);
		type_text(&app, "close tab");
		press(&app, ENTER);
		test::eq(ws.get(&app)!!.tabs.len(), 1);

		// File: Close Window
		press_primary(&app, 'p', shift: true);
		type_text(&app, "close window");
		press(&app, ENTER);
		test::@check(app.window.close_asked);
	};
}

fn void file_search_walks_workspace_skips_git_and_build_and_opens_fuzzy_match() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step3_file_search")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend(".git")!!, recursive: true)!!;
		path::mkdir(root.tappend("build")!!, recursive: true)!!;
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		path::mkdir(root.tappend("docs")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		file::save(root.tappend(".git", "HEAD")!!, "ref: refs/heads/main\n")!!;
		file::save(root.tappend("build", "artifact.o")!!, "obj")!!;
		file::save(root.tappend("src", "main.c3")!!, "module main;\n")!!;
		file::save(root.tappend("src", "workspace.c3")!!, "module ws;\n")!!;
		file::save(root.tappend("docs", "roadmap.md")!!, "# Roadmap\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app, root_dir: root);

		// Cmd/Ctrl+P walks workspace files, skipping .git and build
		press_primary(&app, 'p');
		test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);
		test::eq(ws.get(&app)!!.palette_files.len(), 3);
		test::eq(ws.get(&app)!!.palette_files[0].rel_path, "docs/roadmap.md");
		test::eq(ws.get(&app)!!.palette_files[1].rel_path, "src/main.c3");
		test::eq(ws.get(&app)!!.palette_files[2].rel_path, "src/workspace.c3");
		kit::CommandPalette* file_pal = ws.get(&app)!!.palette.get(&app)!!;
		test::eq(file_pal.items[0].icon.svg, qbui::icon(Lucide.FILE_TEXT).svg);
		test::eq(file_pal.items[1].icon.svg, qbui::icon(Lucide.FILE_CODE).svg);

		// Fuzzy match "ws" opens src/workspace.c3
		type_text(&app, "ws");
		press(&app, ENTER);
		test::@check(!ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "workspace.c3");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "module ws;\n");

		// Fuzzy match "rdmp" opens docs/roadmap.md in a second tab
		press_primary(&app, 'p');
		type_text(&app, "rdmp");
		press(&app, ENTER);
		test::eq(ws.get(&app)!!.tabs.len(), 2);
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "roadmap.md");
	};
}

fn void palette_supports_mode_switching_and_select_all_inside_search_input() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "keep me");

	// Open command palette, type wrong query, press primary+a to replace query without touching the editor
	press_primary(&app, 'p', shift: true);
	type_text(&app, "wrong");
	press_primary(&app, 'a');
	type_text(&app, "wrap");
	test::eq(ws.get(&app)!!.palette.get(&app)!!.input.get(&app)!!.text(), "wrap");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "keep me");
	};

	// Press primary+p while command palette is open to switch straight into file search
	press_primary(&app, 'p');
	test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
	test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);

	// Escape dismisses and returns focus to the editor
	press(&app, ESCAPE);
	test::@check(!ws.get(&app)!!.palette.get(&app)!!.open);
	type_text(&app, "!");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "!keep me");
	};
}
