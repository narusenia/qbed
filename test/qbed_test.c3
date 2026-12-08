module qbed_test;
import qbed, qbui, qbui::kit, qbui::entity, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro WorkspaceHandle @open_workspace(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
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

fn void click_label(App* app, String label) {
	Element* found = qbui::find_text(app.root_tree(), label);
	test::@check(found != null, "element with label %s not found", label);
	app.click_element(found);
}

fn void click_tab(App* app, String label) {
	Element* found = find_tab_text(app.root_tree(), label);
	test::@check(found != null, "tab with label %s not found", label);
	app.click_element(found);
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
	app.click_element(close_btn);
}

fn void click_tree_item(App* app, String label) {
	Element* found = find_tree_text(app.root_tree(), label);
	test::@check(found != null, "tree item %s not found", label);
	app.click_element(found);
}

module qbed_test @test;
import qbed, qbed_test_util, qbui, qbui::kit, qbui::entity, std::io::file, std::io::path, std::time;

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

	app.type_text("!");
	test::@check(ws.get(&app)!!.active_editor().get(&app)!!.modified());
	test::@check(app.window.edited);
	test::@check(app.window.close_guard.deliver != null);

	app.press("primary+z");
	test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.modified());
	test::@check(!app.window.edited);
	test::@check(app.window.close_guard.deliver == null);
}

fn void primary_s_saves_the_file_and_clears_modified_state() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step2_save");
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);
		path::Path tmp = dir.tappend("qbed_step2_save_test.txt")!!;
		String file_path = tmp;
		file::save(file_path, "before\n")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "before\n");
		app.type_text("after ");
		test::@check(app.window.edited);

		app.press("primary+s");
		test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.modified());
		test::@check(!app.window.edited);
		test::eq(ws.get(&app)!!.status, "Saved");
		test::eq((String)file::load_temp(file_path)!!, "after before\n");

		// editing again clears the transient status message
		app.type_text("!");
		test::eq(ws.get(&app)!!.status, "");
	};
}

fn void closing_an_unmodified_tab_and_empty_window_works_immediately() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "clean");

	// primary+w closes the active tab
	app.press("primary+w");
	test::eq(ws.get(&app)!!.tabs.len(), 0);
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
	test::@check(!app.window.close_asked);

	// primary+w with no open tabs closes the window
	app.press("primary+w");
	test::@check(app.window.close_asked);
}

fn void closing_with_unsaved_changes_asks_blocks_typing_and_cancels_on_escape() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "abc");
	app.type_text("X");
	test::@check(app.window.close_guard.deliver != null);

	app.request_close();
	app.step();
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_WINDOW);
	test::@check(!app.window.close_asked);
	test::@check(qbui::find_text(app.root_tree(), "Save changes to notes.txt?") != null);

	// typing while the dialog is open must not leak into the editor behind it
	app.type_text("LEAK");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "Xabc");
	};

	app.press("escape");
	test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
	test::@check(!app.window.close_asked);

	// focus stays on the editor after cancelling
	app.type_text("Y");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "XYabc");
	};
}

fn void close_dialog_save_writes_file_and_closes_window() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step2_close_save");
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);
		path::Path tmp = dir.tappend("qbed_step2_close_save.txt")!!;
		String file_path = tmp;
		file::save(file_path, "orig")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "orig");
		app.type_text("new ");
		app.request_close();
		app.step();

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
		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step2_close_discard");
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);
		path::Path tmp = dir.tappend("qbed_step2_close_discard.txt")!!;
		String file_path = tmp;
		file::save(file_path, "keep")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "keep");
		app.type_text("drop ");
		app.request_close();
		app.step();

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
	app.step();
	test::eq(e.look.box.bg, qbed::LIGHT_THEME.background);
	test::eq(e.look.caret, qbed::LIGHT_THEME.primary);
}

fn void open_file_reuses_empty_tab_deduplicates_and_reports_errors() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step2_open");
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);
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
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, a));
		};
		app.step();
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active_path(), (String)a);
		test::eq(app.window.title, "qbed_step2_open_a.txt — qbed");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "alpha\n");

		// opening a second file creates a second tab
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, b));
		};
		app.step();
		test::eq(ws.get(&app)!!.tabs.len(), 2);
		test::eq(ws.get(&app)!!.active, 1);
		test::eq(ws.get(&app)!!.active_path(), (String)b);

		// re-opening the first file switches back without duplicating
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, a));
		};
		app.step();
		test::eq(ws.get(&app)!!.tabs.len(), 2);
		test::eq(ws.get(&app)!!.active, 0);

		// binary files are refused without adding a tab
		ws.@update(&app ; cx, w) {
			test::@check(!w.open_file(cx, bin));
		};
		test::@check(ws.get(&app)!!.status_error);
		test::eq(ws.get(&app)!!.tabs.len(), 2);

		// missing files report an error and keep the active tab
		path::Path missing = dir.tappend("qbed_step2_does_not_exist_999.txt")!!;
		ws.@update(&app ; cx, w) {
			test::@check(!w.open_file(cx, missing));
		};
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

		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step2_cli");
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);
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
		path::Path sandbox = qbed_test_util::unique_temp_dir("qbed_step2_ws");
		path::Path root = sandbox.tappend("qbed_step2_workspace_dir")!!;
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		defer (void)path::rmtree(sandbox);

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
		app.type_text("// edited\n");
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
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step2_tab_close");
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
		app.type_text("!");
		test::@check(ws.get(&app)!!.tabs[1].editor.get(&app)!!.modified());

		// close clean tab one.c3 via its close button
		click_tab_close(&app, "one.c3");
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active, 0);
		test::eq(ws.get(&app)!!.active_path(), (String)two);

		// close modified tab two.c3 via its close button -> asks first
		click_tab_close(&app, "two.c3");
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_TAB);
		test::@check(qbui::find_text(app.root_tree(), "Save changes to two.c3?") != null);

		// cancel returns focus to editor and keeps tab open
		app.press("escape");
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.NONE);
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		app.type_text("?");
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
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step2_multi_close");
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
		app.type_text("1:");
		click_tree_item(&app, "second.c3");
		app.type_text("2:");

		app.request_close();
		app.step();
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_WINDOW);
		test::@check(qbui::find_text(app.root_tree(), "Save changes to first.c3?") != null);
		test::@check(!app.window.close_asked);

		// save first.c3 -> advances to second.c3 without closing yet
		click_label(&app, "Save");
		test::@check(!app.window.close_asked);
		test::eq(ws.get(&app)!!.pending, qbed::PendingAction.CLOSE_WINDOW);
		test::@check(qbui::find_text(app.root_tree(), "Save changes to second.c3?") != null);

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

	app.press("primary+b");
	test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
	test::@check(app.focused(ed));
	app.type_text("!");
	@pool() {
		test::eq(ed.get(&app)!!.text(tmem), "!hello");
	};

	app.press("primary+b");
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
		if (!find_tree_text(app.root_tree(), "workspace.c3")) {
			ws.get(&app)!!.tree.@change(&app ; kit::FileTree* ft) {
				ft.scroll.y = 300;
			};
			app.step();
		}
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
	for (int i = 0; i < 14; i++) app.press("primary+n");
	test::eq(ws.get(&app)!!.tabs.len(), 15);
	qbed::Workspace* w = ws.get(&app)!!;
	kit::Dock* d = w.dock.get(&app)!!;
	int group = d.panels[w.tabs[0].dock_panel].group;
	test::@check(d.nodes[group].scroll.max_x > 0);
}

fn void middle_clicking_a_tab_closes_it_and_duplicate_names_show_parent_hint() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step2_dup_tabs");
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
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, a));
			test::@check(w.open_file(cx, b));
		};
		app.step();

		// both tabs share basename "main.c3", so parent folder hints appear in the tab bar
		test::@check(find_tab_text(app.root_tree(), "alpha") != null);
		test::@check(find_tab_text(app.root_tree(), "beta") != null);

		// middle-click closes the tab under the pointer
		Element* tab_label = find_tab_text(app.root_tree(), "alpha");
		test::@check(tab_label != null);
		app.click_element(tab_label, qbui::MIDDLE_BUTTON);
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active_path(), (String)b);
	};
}

fn void workspace_title_bar_shows_folder_and_file_and_open_folder_loads_sidebar() {
	@pool() {
		path::Path sandbox = qbed_test_util::unique_temp_dir("qbed_step2_of");
		path::Path root = sandbox.tappend("qbed_step2_open_folder")!!;
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(sandbox);

		path::Path note = root.tappend("note.txt")!!;
		file::save(note, "hello")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = @open_workspace(&app);
		app.press("primary+b");
		test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));

		// opening a folder reveals the Files panel and updates the custom title bar
		ws.@update(&app ; cx, w) {
			test::@check(w.open_folder(cx, root));
		};
		app.step();
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
		test::eq(ws.get(&app)!!.root_dir, (String)root);
		test::eq(app.window_area(500, 16), WindowArea.DRAG);

		// clicking the file in the tree opens it and displays it in the title bar
		click_tree_item(&app, "note.txt");
		Element* bar_ws = qbui::find_text(app.root_tree(), "qbed_step2_open_folder");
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
	app.press("primary+shift+p");
	kit::CommandPalette* pal = ws.get(&app)!!.palette.get(&app)!!;
	test::@check(pal.open);
	test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.COMMANDS);
	test::eq(pal.items.len(), menu_commands);
	foreach (i, entry : app.menus.bar_entries) {
		test::eq(pal.items[i].shortcut, entry.item.keys);
	}

	// typing in the palette filters commands and does not leak into the editor behind it
	app.type_text("sidebar");
	test::eq(pal.filtered.len(), 1);
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "hello");
	};

	// pressing Cmd/Ctrl+Shift+P again toggles the command palette closed and restores editor focus
	app.press("primary+shift+p");
	test::@check(!ws.get(&app)!!.palette.get(&app)!!.open);
	test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.NONE);
	app.type_text("!");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "!hello");
	};
}

fn void workspace_commands_can_be_run_from_the_command_palette() {
	App app;
	defer app.free();
	@pool() {
		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step3_palette");
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);
		path::Path tmp = dir.tappend("qbed_step3_palette_save.txt")!!;
		String file_path = tmp;
		file::save(file_path, "alpha")!!;
		defer (void)file::delete(file_path);

		WorkspaceHandle ws = @open_workspace(&app, path: file_path, text: "alpha");

		// View: Toggle Sidebar
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
		app.press("primary+shift+p");
		app.type_text("toggle sidebar");
		app.press("enter");
		test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));

		// View: Toggle Wrap Lines
		test::@check(ws.get(&app)!!.wrap);
		app.press("primary+shift+p");
		app.type_text("wrap lines");
		app.press("enter");
		test::@check(!ws.get(&app)!!.wrap);

		// View: Light Theme -> Dark Theme -> Follow System Theme
		app.press("primary+shift+p");
		app.type_text("light theme");
		app.press("enter");
		test::@check(!app.theme_to.dark);
		test::@check(!ws.get(&app)!!.follows_system_theme);

		app.press("primary+shift+p");
		app.type_text("dark theme");
		app.press("enter");
		test::@check(app.theme_to.dark);

		app.press("primary+shift+p");
		app.type_text("follow system");
		app.press("enter");
		test::@check(ws.get(&app)!!.follows_system_theme);

		// Edit commands run on the active editor after confirming in the palette
		app.type_text("beta ");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "beta alpha");
		app.press("primary+shift+p");
		app.type_text("edit undo");
		app.press("enter");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "alpha");

		app.press("primary+shift+p");
		app.type_text("edit redo");
		app.press("enter");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "beta alpha");

		app.press("primary+shift+p");
		app.type_text("select all");
		app.press("enter");
		app.press("primary+shift+p");
		app.type_text("edit copy");
		app.press("enter");
		app.press("primary+shift+p");
		app.type_text("edit cut");
		app.press("enter");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "");
		app.press("primary+shift+p");
		app.type_text("edit paste");
		app.press("enter");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "beta alpha");

		// File: Save writes to disk
		app.press("primary+shift+p");
		app.type_text("file save");
		app.press("enter");
		test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.modified());
		test::eq((String)file::load_temp(file_path)!!, "beta alpha");

		// File: Quick Open File switches directly into file search mode
		app.press("primary+shift+p");
		app.type_text("quick open");
		app.press("enter");
		test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);
		app.press("escape");

		// File: New File and File: Close Tab
		app.press("primary+shift+p");
		app.type_text("new file");
		app.press("enter");
		test::eq(ws.get(&app)!!.tabs.len(), 2);

		app.press("primary+shift+p");
		app.type_text("close tab");
		app.press("enter");
		test::eq(ws.get(&app)!!.tabs.len(), 1);

		// File: Close Window
		app.press("primary+shift+p");
		app.type_text("close window");
		app.press("enter");
		test::@check(app.window.close_asked);
	};
}

fn void file_search_walks_workspace_skips_git_and_build_and_opens_fuzzy_match() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step3_file_search");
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
		app.press("primary+p");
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
		app.type_text("ws");
		app.press("enter");
		test::@check(!ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "workspace.c3");
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "module ws;\n");

		// Fuzzy match "rdmp" opens docs/roadmap.md in a second tab
		app.press("primary+p");
		app.type_text("rdmp");
		app.press("enter");
		test::eq(ws.get(&app)!!.tabs.len(), 2);
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "roadmap.md");
	};
}

fn void palette_supports_mode_switching_and_select_all_inside_search_input() {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_workspace(&app, path: "notes.txt", text: "keep me");

	// Open file search, type wrong query, press primary+a to replace query without touching the editor
	app.press("primary+p");
	test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
	test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);
	app.type_text("wrong");
	app.press("primary+a");
	app.type_text("wrap");
	test::eq(ws.get(&app)!!.palette.get(&app)!!.input.get(&app)!!.text(), "wrap");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "keep me");
	};

	// Press primary+shift+p while file search is open to switch straight into the command palette
	app.press("primary+shift+p");
	test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
	test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.COMMANDS);

	// shortcut: qbui gap kit::CommandPalette binds ctrl+p to step(-1), remove when qbui has it
	// On Linux and Windows primary+p is ctrl+p, which CommandPalette consumes to move selection up.
	$if env::DARWIN:
		app.press("primary+p");
		test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);
	$endif

	// Escape dismisses and returns focus to the editor
	app.press("escape");
	test::@check(!ws.get(&app)!!.palette.get(&app)!!.open);
	app.type_text("!");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "!keep me");
	};
}
