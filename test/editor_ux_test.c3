module qbed_ux_test;
import qbed, qbui, qbui::entity, qbui::kit, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] UX_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro WorkspaceHandle @open_ux_ws(App* app, String path = "", String text = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : UX_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

fn bool has_bg_run_at(TextRun[] runs, sz offset) {
	foreach (r : runs) {
		if (offset >= r.start && offset < r.end && r.background.a > 0) return true;
	}
	return false;
}

module qbed_ux_test @test;
import qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, std::io::file, std::io::path, std::time;

fn void completion_popup_look_and_detail_formatting_stay_compact() {
	Theme dark = qbed::DARK_THEME;
	kit::TextLook look = qbed::completion_look(&dark);
	test::@check(look.own_box);
	test::@check(look.box.max_w > 0 && look.box.max_w <= 460);
	test::@check(look.box.clip);

	@pool() {
		String short_sig = qbed::format_completion_detail(tmem, "  fn int   add(int a, int b) \n");
		test::eq(short_sig, "fn int add(int a, int b)");

		String long_sig = qbed::format_completion_detail(
			tmem,
			"fn entity::Handle{Workspace} create_workspace(App* app,\n\tFontId font = 0, String path = \"\")"
		);
		test::eq(
			long_sig,
			"fn entity::Handle{Workspace} create_workspace(App* app, FontId font = 0, String path = \"\")"
		);
	};
}

fn void find_helpers_and_line_column_parser_handle_wrapping_case_and_validation() {
	String text = "Alpha beta\nalpha gamma\nALPHA\n";
	qbed::FindMatch m1 = qbed::find_match(text, "alpha", 0, case_sensitive: false, forward: true)!!;
	test::eq(m1.start, 0);
	test::eq(m1.end, 5);

	qbed::FindMatch m2 = qbed::find_match(text, "alpha", m1.end, case_sensitive: false, forward: true)!!;
	test::eq(m2.start, 11);

	qbed::FindMatch m_wrap = qbed::find_match(text, "alpha", 28, case_sensitive: false, forward: true)!!;
	test::eq(m_wrap.start, 0);

	qbed::FindMatch m_prev = qbed::find_match(text, "alpha", 0, case_sensitive: false, forward: false)!!;
	test::eq(m_prev.start, 23);

	qbed::FindSummary sum = qbed::summarize_find_matches(text, "alpha", 11, 16, case_sensitive: false);
	test::eq(sum.total, 3);
	test::eq(sum.current, 2);

	qbed::FindSummary exact = qbed::summarize_find_matches(text, "alpha", 11, 16, case_sensitive: true);
	test::eq(exact.total, 1);
	test::eq(exact.current, 1);

	sz line = 0;
	sz col = 0;
	test::@check(qbed::parse_line_column("42", &line, &col));
	test::eq(line, 42);
	test::eq(col, 1);
	test::@check(qbed::parse_line_column(" 12 : 7 ", &line, &col));
	test::eq(line, 12);
	test::eq(col, 7);
	test::@check(!qbed::parse_line_column("0", &line, &col));
	test::@check(!qbed::parse_line_column("abc", &line, &col));
	test::@check(!qbed::parse_line_column("5:0", &line, &col));
}

fn void find_bar_searches_highlights_steps_and_closes_cleanly() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_ux_test::@open_ux_ws(
		&app,
		path: "sample.c3",
		text: "Alpha one\nalpha two\nALPHA three\n"
	);

	// Cmd/Ctrl+F opens the Find bar and focuses its input.
	app.press("primary+f");
	test::@check(ws.get(&app)!!.find_open);
	app.type_text("alpha");

	test::@check(qbui::find_text(app.root_tree(), "1 / 3") != null);
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
	test::eq(ed.selection().anchor, 0);
	test::eq(ed.caret(), 5);

	// Matching lines receive background highlight runs without losing syntax coloring.
	Element* second_line = qbui::find_text(app.root_tree(), "alpha two");
	test::@check(second_line != null && qbed_ux_test::has_bg_run_at(second_line.runs, 0));

	// Enter advances to match 2 / 3, then 3 / 3, then wraps to 1 / 3.
	app.press("enter");
	test::@check(qbui::find_text(app.root_tree(), "2 / 3") != null);
	test::eq(ed.selection().anchor, 10);

	app.press("enter");
	test::@check(qbui::find_text(app.root_tree(), "3 / 3") != null);
	test::eq(ed.selection().anchor, 20);

	app.press("enter");
	test::@check(qbui::find_text(app.root_tree(), "1 / 3") != null);

	// Shift+Enter steps backward, wrapping to 3 / 3.
	app.press("shift+enter");
	test::@check(qbui::find_text(app.root_tree(), "3 / 3") != null);

	// Toggling case sensitivity narrows to only exact "alpha" (1 / 1).
	ws.@update(&app ; cx, w) {
		w.toggle_find_case(cx);
	};
	app.step();
	test::@check(qbui::find_text(app.root_tree(), "1 / 1") != null);
	test::eq(ed.selection().anchor, 10);

	// Escape closes the Find bar, removes highlights and restores editor focus.
	app.press("escape");
	test::@check(!ws.get(&app)!!.find_open);
	Element* line_after = qbui::find_text(app.root_tree(), "alpha two");
	test::@check(line_after != null && !qbed_ux_test::has_bg_run_at(line_after.runs, 0));
}

fn void go_to_line_and_tab_cycling_navigate_cleanly() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_ux_test::@open_ux_ws(&app, path: "a.c3", text: "line 1\nline 2\nline 3 text\nline 4\n");

	// Ctrl+G opens Go to Line and jumps to 3:6.
	app.press("ctrl+g");
	test::@check(ws.get(&app)!!.goto_open);
	app.type_text("3:6");
	app.press("enter");

	test::@check(!ws.get(&app)!!.goto_open);
	qbed::CaretPosition pos = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
	test::eq(pos.line, 3);
	test::eq(pos.column, 6);

	// Open two more tabs and cycle forward and backward with primary+shift+] / [.
	app.press("primary+n");
	app.press("primary+n");
	test::eq(ws.get(&app)!!.tabs.len(), 3);
	test::eq(ws.get(&app)!!.active, 2);

	app.press("primary+shift+]");
	test::eq(ws.get(&app)!!.active, 0);

	app.press("primary+shift+[");
	test::eq(ws.get(&app)!!.active, 2);
}

fn void context_menu_shows_compact_zed_layout_with_formatted_shortcuts() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_ux_test::@open_ux_ws(&app, path: "demo.c3", text: "module demo;\n");

	// Right-click inside the editor pane to open the drawn context menu.
	app.click(400, 140, qbui::RIGHT_BUTTON);

	test::@check(app.menus.context_open);
	Element* item = qbui::find_text(app.root_tree(), "Go to Definition");
	test::@check(item != null && item.parent != null && item.parent.parent != null);
	// Compact popover has comfortable minimum width and formatted shortcut labels.
	Element* menu_card = item.parent.parent;
	test::@check(menu_card.rect.w >= 236f);
	test::@check(qbui::find_text(app.root_tree(), "F12") != null);
	test::@check(qbui::find_text(app.root_tree(), "Find…") != null);
}

fn void toasts_report_saves_and_settings_errors_with_output_action() {
	@pool() {
		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step8_toasts");
		if (path::exists(dir)) (void)path::rmtree(dir);
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);

		path::Path note = dir.tappend("note.txt")!!;
		file::save(note, "hello\n")!!;
		path::Path themes = dir.tappend(qbed::THEMES_FILE_NAME)!!;
		file::save(themes, `{ invalid`)!!;

		App app;
		app.init(mem);
		defer app.free();
		app.set_time((Duration)0);
		app.set_theme(qbed::DARK_THEME, (Duration)0);
		foreach (name : qbed_ux_test::UX_TEST_FONTS) {
			if (@ok(app.load_system_font(name))) break;
		}
		WorkspaceHandle ws = qbed::create_workspace(
			&app,
			path: note,
			text: "hello\n",
			enable_lsp: false,
			config_dir: dir
		);
		app.set_root(ws);
		entity::Handle{kit::Editor} ed = ws.get(&app)!!.active_editor();
		if (ed.generation) app.focus(ed);
		app.step(1000, 640);
		app.step();

		// Startup malformed themes.json shows a persistent ERROR toast with an "Output" action button.
		kit::Toaster* toaster = ws.get(&app)!!.toaster.get(&app)!!;
		test::eq(toaster.toasts.len(), 1);
		test::eq(toaster.toasts[0].kind, kit::ToastKind.ERROR);
		test::eq(toaster.toasts[0].title, "Settings error");
		test::eq(toaster.toasts[0].duration, kit::TOAST_FOREVER);
		Element* action_btn = qbui::find_text(app.root_tree(), "Output");
		test::@check(action_btn != null, "settings error toast should show an Output action button");
		test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_OUTPUT));

		// Clicking the "Output" action opens the Output panel and dismisses the toast.
		app.click_element(action_btn);
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_OUTPUT));
		test::@check(toaster.toasts[0].dismissed);

		// Saving a file pushes a SUCCESS toast showing the file name.
		app.focus(ed);
		app.type_text("!");
		app.press("primary+s");
		test::@check(toaster.toasts.len() >= 1);
		kit::Toast* latest = toaster.toasts[^1];
		test::eq(latest.kind, kit::ToastKind.SUCCESS);
		test::eq(latest.title, "Saved");
		test::@check(latest.description.ends_with("note.txt"));
	};
}

fn void headless_skins_render_compact_title_bar_file_tree_and_command_palette() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step8_headless_skins");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);
		file::save(root.tappend("hello.c3")!!, "module hello;\n")!!;

		App app;
		app.init(mem);
		defer app.free();
		app.set_theme(qbed::DARK_THEME, (Duration)0);
		foreach (name : qbed_ux_test::UX_TEST_FONTS) {
			if (@ok(app.load_system_font(name))) break;
		}
		WorkspaceHandle ws = qbed::create_workspace(&app, root_dir: root, enable_lsp: false);
		app.set_root(ws);
		app.step(1000, 640);

		// Custom file tree skin renders compact 22px rows.
		test::eq_approx(ws.get(&app)!!.tree.get(&app)!!.row_height, qbed::WORKSPACE_FILE_TREE_ROW_HEIGHT, places: 2);

		// Headless title bar keeps the center draggable while offering clickable Quick Open on the right.
		test::eq(app.window_area(500, 16), WindowArea.DRAG);
		String expected_chord = kit::format_chord("primary+p");
		Element* search_btn = qbui::find_text(app.root_tree(), expected_chord);
		test::@check(search_btn != null && search_btn.rect.y < kit::TITLE_BAR_HEIGHT);
		float bx = search_btn.rect.x + search_btn.rect.w / 2;
		float by = search_btn.rect.y + search_btn.rect.h / 2;
		test::eq(app.window_area(bx, by), WindowArea.NORMAL);
		app.click_element(search_btn);
		test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);

		// Custom palette skin renders compact 26px rows with fuzzy match highlighting.
		app.type_text("hl");
		test::eq_approx(
			ws.get(&app)!!.palette.get(&app)!!.look.row_height,
			qbed::WORKSPACE_PALETTE_ROW_HEIGHT,
			places: 2
		);
		app.press("enter");
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "hello.c3");
	};
}

fn void edit_chords_route_directly_to_focused_editor_palette_find_and_goto_fields() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_ux_test::@open_ux_ws(&app, path: "note.txt", text: "hello");

	// 1. Editor: select all, copy, paste twice, undo.
	app.press("primary+a");
	app.press("primary+c");
	app.press("right");
	app.press("primary+v");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "hellohello");
	};
	app.press("primary+z");
	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "hello");
	};

	// 2. Command Palette input: select all, cut, paste, undo without touching editor.
	app.press("primary+shift+p");
	app.type_text("wrap");
	app.press("primary+a");
	app.press("primary+x");
	test::eq(ws.get(&app)!!.palette.get(&app)!!.input.get(&app)!!.text(), "");
	app.press("primary+v");
	test::eq(ws.get(&app)!!.palette.get(&app)!!.input.get(&app)!!.text(), "wrap");
	app.press("primary+z");
	test::eq(ws.get(&app)!!.palette.get(&app)!!.input.get(&app)!!.text(), "");
	app.press("escape");

	// 3. Inline Find field: select all, copy, paste, undo without touching editor.
	app.press("primary+f");
	app.type_text("abc");
	app.press("primary+a");
	app.press("primary+c");
	app.press("right");
	app.press("primary+v");
	test::eq(ws.get(&app)!!.find_input.get(&app)!!.text(), "abcabc");
	app.press("primary+z");
	test::eq(ws.get(&app)!!.find_input.get(&app)!!.text(), "abc");
	app.press("escape");

	// 4. Go to Line field: select all, cut, paste, undo without touching editor.
	app.press("ctrl+g");
	app.type_text("42");
	app.press("primary+a");
	app.press("primary+x");
	test::eq(ws.get(&app)!!.goto_input.get(&app)!!.text(), "");
	app.press("primary+v");
	test::eq(ws.get(&app)!!.goto_input.get(&app)!!.text(), "42");
	app.press("primary+z");
	test::eq(ws.get(&app)!!.goto_input.get(&app)!!.text(), "");
	app.press("escape");

	@pool() {
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "hello");
	};
}
