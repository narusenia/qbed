module qbed_ux_test;
import qbed, qbui, qbui::entity, qbui::kit, std::os::env, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] UX_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro void @step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 1000, 640, tmem, &app.fonts);
	};
}

macro WorkspaceHandle @open_ux_ws(App* app, String path = "", String text = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : UX_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.set_focus(ed.index, ed.generation);
	@step(app);
	return ws;
}

macro void press_key(App* app, Key key, Modifiers mods = { }) {
	app.key({ .kind = KEY_DOWN, .key = key, .mods = mods });
	app.key({ .kind = KEY_UP, .key = key, .mods = mods });
	@step(app);
}

macro void press_primary(App* app, char ch, bool shift = false) {
	press_key(app, (Key)ch, { .cmd = env::DARWIN, .ctrl = !env::DARWIN, .shift = shift });
}

fn Element* find_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_text(c, target);
		if (found) return found;
	}
	return null;
}

fn bool has_bg_run_at(TextRun[] runs, sz offset) {
	foreach (r : runs) {
		if (offset >= r.start && offset < r.end && r.background.a > 0) return true;
	}
	return false;
}

module qbed_ux_test @test;
import qbed, qbui, qbui::entity, qbui::kit, std::io::file, std::io::path, std::os::env, std::time;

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
	qbed_ux_test::press_primary(&app, 'f');
	test::@check(ws.get(&app)!!.find_open);
	app.text({ .kind = TEXT, .text = "alpha" });
	qbed_ux_test::@step(&app);

	test::@check(qbed_ux_test::find_text(app.root_tree(), "1 / 3") != null);
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
	test::eq(ed.selections[ed.primary].anchor, 0);
	test::eq(ed.selections[ed.primary].caret, 5);

	// Matching lines receive background highlight runs without losing syntax coloring.
	Element* second_line = qbed_ux_test::find_text(app.root_tree(), "alpha two");
	test::@check(second_line != null && qbed_ux_test::has_bg_run_at(second_line.runs, 0));

	// Enter advances to match 2 / 3, then 3 / 3, then wraps to 1 / 3.
	qbed_ux_test::press_key(&app, ENTER);
	test::@check(qbed_ux_test::find_text(app.root_tree(), "2 / 3") != null);
	test::eq(ed.selections[ed.primary].anchor, 10);

	qbed_ux_test::press_key(&app, ENTER);
	test::@check(qbed_ux_test::find_text(app.root_tree(), "3 / 3") != null);
	test::eq(ed.selections[ed.primary].anchor, 20);

	qbed_ux_test::press_key(&app, ENTER);
	test::@check(qbed_ux_test::find_text(app.root_tree(), "1 / 3") != null);

	// Shift+Enter steps backward, wrapping to 3 / 3.
	qbed_ux_test::press_key(&app, ENTER, { .shift = true });
	test::@check(qbed_ux_test::find_text(app.root_tree(), "3 / 3") != null);

	// Toggling case sensitivity narrows to only exact "alpha" (1 / 1).
	Cx cx = { .app = &app, .entity = ws.index };
	ws.get(&app)!!.toggle_find_case(&cx);
	qbed_ux_test::@step(&app);
	test::@check(qbed_ux_test::find_text(app.root_tree(), "1 / 1") != null);
	test::eq(ed.selections[ed.primary].anchor, 10);

	// Escape closes the Find bar, removes highlights and restores editor focus.
	qbed_ux_test::press_key(&app, ESCAPE);
	test::@check(!ws.get(&app)!!.find_open);
	Element* line_after = qbed_ux_test::find_text(app.root_tree(), "alpha two");
	test::@check(line_after != null && !qbed_ux_test::has_bg_run_at(line_after.runs, 0));
}

fn void go_to_line_and_tab_cycling_navigate_cleanly() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_ux_test::@open_ux_ws(&app, path: "a.c3", text: "line 1\nline 2\nline 3 text\nline 4\n");

	// Ctrl+G opens Go to Line and jumps to 3:6.
	qbed_ux_test::press_key(&app, (Key)'g', { .ctrl = true });
	test::@check(ws.get(&app)!!.goto_open);
	app.text({ .kind = TEXT, .text = "3:6" });
	qbed_ux_test::@step(&app);
	qbed_ux_test::press_key(&app, ENTER);

	test::@check(!ws.get(&app)!!.goto_open);
	qbed::CaretPosition pos = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
	test::eq(pos.line, 3);
	test::eq(pos.column, 6);

	// Open two more tabs and cycle forward and backward with primary+shift+] / [.
	qbed_ux_test::press_primary(&app, 'n');
	qbed_ux_test::press_primary(&app, 'n');
	test::eq(ws.get(&app)!!.tabs.len(), 3);
	test::eq(ws.get(&app)!!.active, 2);

	qbed_ux_test::press_primary(&app, ']', shift: true);
	test::eq(ws.get(&app)!!.active, 0);

	qbed_ux_test::press_primary(&app, '[', shift: true);
	test::eq(ws.get(&app)!!.active, 2);
}

fn void context_menu_shows_compact_zed_layout_with_formatted_shortcuts() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_ux_test::@open_ux_ws(&app, path: "demo.c3", text: "module demo;\n");

	// Right-click inside the editor pane to open the drawn context menu.
	app.pointer({ .kind = POINTER_DOWN, .x = 400, .y = 140, .button = qbui::RIGHT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = 400, .y = 140, .button = qbui::RIGHT_BUTTON });
	qbed_ux_test::@step(&app);

	test::@check(app.menus.context_open);
	Element* item = qbed_ux_test::find_text(app.root_tree(), "Go to Definition");
	test::@check(item != null && item.parent != null && item.parent.parent != null);
	// Compact popover has comfortable minimum width and formatted shortcut labels.
	Element* menu_card = item.parent.parent;
	test::@check(menu_card.rect.w >= 236f);
	test::@check(qbed_ux_test::find_text(app.root_tree(), "F12") != null);
	test::@check(qbed_ux_test::find_text(app.root_tree(), "Find…") != null);
}

fn void toasts_report_saves_and_settings_errors_with_output_action() {
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!.tappend("qbed_step8_toasts")!!;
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
		if (ed.generation) app.set_focus(ed.index, ed.generation);
		qbed_ux_test::@step(&app);
		qbed_ux_test::@step(&app);

		// Startup malformed themes.json shows a persistent ERROR toast with an "Output" action button.
		kit::Toaster* toaster = ws.get(&app)!!.toaster.get(&app)!!;
		test::eq(toaster.toasts.len(), 1);
		test::eq(toaster.toasts[0].kind, kit::ToastKind.ERROR);
		test::eq(toaster.toasts[0].title, "Settings error");
		test::eq(toaster.toasts[0].duration, kit::TOAST_FOREVER);
		Element* action_btn = qbed_ux_test::find_text(app.root_tree(), "Output");
		test::@check(action_btn != null, "settings error toast should show an Output action button");
		test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_OUTPUT));

		// Clicking the "Output" action opens the Output panel and dismisses the toast.
		float ax = action_btn.rect.x + action_btn.rect.w / 2;
		float ay = action_btn.rect.y + action_btn.rect.h / 2;
		app.pointer({ .kind = POINTER_DOWN, .x = ax, .y = ay, .button = qbui::LEFT_BUTTON, .clicks = 1 });
		app.pointer({ .kind = POINTER_UP, .x = ax, .y = ay, .button = qbui::LEFT_BUTTON });
		qbed_ux_test::@step(&app);
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_OUTPUT));
		test::@check(toaster.toasts[0].dismissed);

		// Saving a file pushes a SUCCESS toast showing the file name.
		app.set_focus(ed.index, ed.generation);
		app.text({ .kind = TEXT, .text = "!" });
		qbed_ux_test::@step(&app);
		qbed_ux_test::press_primary(&app, 's');
		test::@check(toaster.toasts.len() >= 1);
		kit::Toast* latest = toaster.toasts[^1];
		test::eq(latest.kind, kit::ToastKind.SUCCESS);
		test::eq(latest.title, "Saved");
		test::@check(latest.description.ends_with("note.txt"));
	};
}

fn void headless_skins_render_compact_title_bar_file_tree_and_command_palette() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step8_headless_skins")!!;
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
		qbed_ux_test::@step(&app);

		// Custom file tree skin renders compact 22px rows.
		test::eq_approx(ws.get(&app)!!.tree.get(&app)!!.row_height, qbed::WORKSPACE_FILE_TREE_ROW_HEIGHT, places: 2);

		// Headless title bar keeps the center draggable while offering clickable Quick Open on the right.
		test::eq(app.window_area(500, 16), WindowArea.DRAG);
		String expected_chord = kit::format_chord("primary+p", tmem);
		Element* search_btn = qbed_ux_test::find_text(app.root_tree(), expected_chord);
		test::@check(search_btn != null && search_btn.rect.y < kit::TITLE_BAR_HEIGHT);
		float bx = search_btn.rect.x + search_btn.rect.w / 2;
		float by = search_btn.rect.y + search_btn.rect.h / 2;
		test::eq(app.window_area(bx, by), WindowArea.NORMAL);
		app.pointer({ .kind = POINTER_DOWN, .x = bx, .y = by, .button = qbui::LEFT_BUTTON, .clicks = 1 });
		app.pointer({ .kind = POINTER_UP, .x = bx, .y = by, .button = qbui::LEFT_BUTTON });
		qbed_ux_test::@step(&app);
		test::@check(ws.get(&app)!!.palette.get(&app)!!.open);
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);

		// Custom palette skin renders compact 26px rows with fuzzy match highlighting.
		app.text({ .kind = TEXT, .text = "hl" });
		qbed_ux_test::@step(&app);
		test::eq_approx(
			ws.get(&app)!!.palette.get(&app)!!.look.row_height,
			qbed::WORKSPACE_PALETTE_ROW_HEIGHT,
			places: 2
		);
		qbed_ux_test::press_key(&app, ENTER);
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "hello.c3");
	};
}
