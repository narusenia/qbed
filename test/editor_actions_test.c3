module qbed_actions_test;
import qbed, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] ACTIONS_TEST_FONTS = {
	"Menlo",
	"Helvetica",
	"DejaVu Sans Mono",
	"DejaVu Sans",
	"Consolas",
	"Segoe UI",
};

macro WorkspaceHandle @open_actions_ws(
	App* app,
	String path = "",
	String text = "",
	String root_dir = "",
	String config_dir = ""
) {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : ACTIONS_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(
		app,
		path: path,
		text: text,
		root_dir: root_dir,
		enable_lsp: false,
		config_dir: config_dir
	);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

fn bool has_tab_highlight_at(TextRun[] runs, sz offset) {
	foreach (r : runs) {
		if (offset >= r.start && offset < r.end && r.background.a > 0 && r.underline) return true;
	}
	return false;
}

fn bool has_bg_at(TextRun[] runs, sz offset) {
	foreach (r : runs) {
		if (offset >= r.start && offset < r.end && r.background.a > 0) return true;
	}
	return false;
}

module qbed_actions_test @test;
import qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path;

fn void editor_uses_kit_whitespace_marks_indent_guides_hard_tabs_and_live_tab_stop() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_actions_test::@open_actions_ws(&app, path: "demo.c3", text: "fn void main() {\n}\n");
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;

	// Defaults: indent guides + auto-indent + hard tabs on, whitespace marks off.
	test::@check(ed.show_indent_guides);
	test::@check(ed.auto_indent);
	test::@check(ed.hard_tabs);
	test::eq(ed.show_whitespace, kit::WhitespaceMarks.NONE);

	// Cycling whitespace maps cleanly onto kit::WhitespaceMarks (`BOUNDARY`, `ALL`, `NONE`).
	ws.@update(&app ; cx, w) {
		w.cycle_whitespace(cx);
	};
	app.step();
	test::eq(ed.show_whitespace, kit::WhitespaceMarks.BOUNDARY);
	ws.@update(&app ; cx, w) {
		w.cycle_whitespace(cx);
	};
	app.step();
	test::eq(ed.show_whitespace, kit::WhitespaceMarks.ALL);

	// Hard tabs inserts a literal `\t`, while toggling `insert_spaces` inserts spaces.
	ws.get(&app)!!.active_editor().@change(&app ; e) {
		e.select(0, 0);
	};
	app.step();
	app.press("tab");
	@pool() {
		test::@check(ed.text(tmem).starts_with("\tfn void"));
	};
	ws.@update(&app ; cx, w) {
		w.set_tab_width(cx, 2);
		w.toggle_insert_spaces(cx);
	};
	app.step();
	test::@check(!ed.hard_tabs);
	test::eq(ed.tab_width, 2);
	app.press("tab");
	@pool() {
		test::@check(ed.text(tmem).starts_with("\t  fn void"));
	};
}

fn void code_editing_actions_comment_move_duplicate_indent_multicaret_and_trim() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_actions_test::@open_actions_ws(
		&app,
		path: "sample.c3",
		text: "int a = 1;  \nint b = a;\nint c = a;\n"
	);

	// Trim trailing whitespace cleans line 1.
	ws.@update(&app ; cx, w) {
		w.trim_trailing_whitespace(cx);
	};
	app.step();
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
	@pool() {
		test::eq(ed.text(tmem), "int a = 1;\nint b = a;\nint c = a;\n");
	};

	// Toggle line comment comments and then uncomments line 1.
	ws.@update(&app ; cx, w) {
		w.toggle_comment(cx);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "// int a = 1;\nint b = a;\nint c = a;\n");
	};
	ws.@update(&app ; cx, w) {
		w.toggle_comment(cx);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "int a = 1;\nint b = a;\nint c = a;\n");
	};

	// Move line 1 down, then back up.
	ws.@update(&app ; cx, w) {
		w.move_lines(cx, 1);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "int b = a;\nint a = 1;\nint c = a;\n");
	};
	ws.@update(&app ; cx, w) {
		w.move_lines(cx, -1);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "int a = 1;\nint b = a;\nint c = a;\n");
	};

	// Duplicate line 1, then undo it.
	ws.@update(&app ; cx, w) {
		w.duplicate_line(cx);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "int a = 1;\nint a = 1;\nint b = a;\nint c = a;\n");
	};
	app.press("primary+z");
	@pool() {
		test::eq(ed.text(tmem), "int a = 1;\nint b = a;\nint c = a;\n");
	};

	// Indent inserts a tab (default insert_spaces == false), then outdent removes it.
	ws.@update(&app ; cx, w) {
		w.indent_lines(cx, outdent: false);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "\tint a = 1;\nint b = a;\nint c = a;\n");
	};
	ws.@update(&app ; cx, w) {
		w.indent_lines(cx, outdent: true);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "int a = 1;\nint b = a;\nint c = a;\n");
	};

	// Select Next Occurrence selects "int" on line 1, then adds a second selection on line 2.
	ed.select(1, 1);
	ws.@update(&app ; cx, w) {
		w.select_next_occurrence(cx);
		w.select_next_occurrence(cx);
	};
	app.step();
	test::eq(ed.selections.len(), 2);

	// Zoom in and reset update font_size live.
	ws.@update(&app ; cx, w) {
		w.zoom_editor(cx, 2f);
	};
	app.step();
	test::eq_approx(ed.font_size, qbed::EDITOR_FONT_SIZE + 2f, places: 2);
	ws.@update(&app ; cx, w) {
		w.reset_zoom(cx);
	};
	app.step();
	test::eq_approx(ed.font_size, qbed::EDITOR_FONT_SIZE, places: 2);
}

fn void editor_settings_json_session_persistence_and_multi_file_cli_work() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step10_settings_session");
		if (path::exists(root)) (void)path::rmtree(root);
		path::Path cfg = root.tappend("cfg")!!;
		path::mkdir(cfg, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path f1 = root.tappend("one.c3")!!;
		path::Path f2 = root.tappend("two.c3")!!;
		file::save(f1, "module one;\nint first = 1;\n")!!;
		file::save(f2, "module two;\nint second = 2;\n")!!;

		// Multi-file CLI target captures directory + first file + extra_paths.
		qbed::StartupTarget target = qbed::load_startup_target(
			tmem,
			{ "qbed", (String)root, (String)f1, (String)f2 }
		)!!;
		test::@check(target.root_dir.len > 0);
		test::@check(target.path.ends_with("one.c3"));
		test::eq(target.extra_paths.len(), 1);
		test::@check(target.extra_paths[0].ends_with("two.c3"));

		// settings.json loads cleanly with JSONC comments and validates bad keys without crashing.
		path::Path settings_path = cfg.tappend("settings.json")!!;
		file::save(
			settings_path,
			`{
			  // custom editor settings
			  "font_size": 15,
			  "tab_width": 2,
			  "insert_spaces": true,
			  "wrap": false,
			  "show_whitespace": "tabs",
			  "format_on_save": true,
			  "max_file_mb": 20,
			}`
		)!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_actions_test::@open_actions_ws(
			&app,
			path: (String)f1,
			text: "module one;\nint first = 1;\n",
			root_dir: (String)root,
			config_dir: (String)cfg
		);
		qbed::Workspace* w = ws.get(&app)!!;
		kit::Editor* ed = w.active_editor().get(&app)!!;
		test::eq_approx(ed.font_size, 15f, places: 2);
		test::eq(ed.tab_width, 2);
		test::@check(!ed.wrap);
		test::eq(w.settings.editor.show_whitespace, qbed::WhitespaceMode.TABS);
		test::@check(w.settings.editor.insert_spaces);
		test::@check(w.settings.editor.format_on_save);

		// Open second file, move caret, and round-trip session.json.
		ws.@update(&app ; cx, wk) {
			test::@check(wk.open_file(cx, (String)f2));
		};
		app.step();
		ws.get(&app)!!.active_editor().@change(&app ; kit::Editor* e2) {
			e2.select(12, 12);
		};
		app.step();

		path::Path sess_path = cfg.tappend("session.json")!!;
		test::@check(qbed::save_workspace_session(ws.get(&app)!!, &app, (String)sess_path));

		qbed::SessionData loaded;
		loaded.init();
		defer loaded.free();
		test::@check(qbed::load_session_file(&loaded, (String)sess_path));
		test::eq(loaded.root_dir, (String)root);
		test::eq(loaded.active_path, (String)f2);
		test::eq(loaded.tabs.len(), 2);
		test::eq(loaded.tabs[1].caret, 12);
	};
}

fn void delete_line_join_lines_sort_lines_line_endings_and_status_pills_work() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_actions_test::@open_actions_ws(&app, path: "demo.c3", text: "cherry\n  apple\nbanana\n");
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;

	// Sort whole file ascending (preserving trailing newline).
	ws.@update(&app ; cx, w) {
		w.sort_lines(cx, descending: false);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "  apple\nbanana\ncherry\n");
	};

	// Sort whole file descending.
	ws.@update(&app ; cx, w) {
		w.sort_lines(cx, descending: true);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "cherry\nbanana\n  apple\n");
	};

	// Join lines merges line 2 ("banana") and line 3 ("  apple") with one space.
	ed.select(7, 7);
	app.step();
	app.press("alt+j");
	@pool() {
		test::eq(ed.text(tmem), "cherry\nbanana apple\n");
	};

	// Delete Line removes line 1 ("cherry\n") via primary+shift+k and is single-step undoable.
	ed.select(0, 0);
	app.step();
	app.press("primary+shift+k");
	@pool() {
		test::eq(ed.text(tmem), "banana apple\n");
	};
	app.press("primary+z");
	@pool() {
		test::eq(ed.text(tmem), "cherry\nbanana apple\n");
	};

	// Selection stats appear in the status bar when text is selected.
	ws.get(&app)!!.active_editor().@change(&app ; e) {
		e.select(0, 6);
	};
	app.step();
	test::@check(qbui::find_text(app.root_tree(), "Ln 1, Col 7 (6 sel)") != null);

	// Line-ending pill shows LF and converts to CRLF and back on click.
	Element* lf_pill = qbui::find_text(app.root_tree(), "LF");
	test::@check(lf_pill != null);
	app.click_element(lf_pill);
	@pool() {
		test::eq(ed.text(tmem), "cherry\r\nbanana apple\r\n");
	};
	Element* crlf_pill = qbui::find_text(app.root_tree(), "CRLF");
	test::@check(crlf_pill != null);
	app.click_element(crlf_pill);
	@pool() {
		test::eq(ed.text(tmem), "cherry\nbanana apple\n");
	};

	// Indentation pill toggles between Tabs and Spaces.
	Element* indent_pill = qbui::find_text(app.root_tree(), "Tabs: 4");
	test::@check(indent_pill != null);
	app.click_element(indent_pill);
	test::@check(ws.get(&app)!!.settings.editor.insert_spaces);
	test::@check(qbui::find_text(app.root_tree(), "Spaces: 4") != null);
}

fn void insert_line_below_above_case_transforms_and_indent_guides_work() @test {
	App app;
	WorkspaceHandle ws = @open_actions_ws(&app, "sample.c3", "    alpha();\n    beta();\n");
	defer app.free();

	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
	test::eq(ed.show_indent_guides, true);

	// Caret in the middle of line 1: primary+enter inserts indented line below without splitting.
	ed.select(6, 6);
	app.step();
	app.press("primary+enter");
	@pool() {
		test::eq(ed.text(tmem), "    alpha();\n    \n    beta();\n");
	};
	test::eq(ed.caret(), (sz)17);

	// Undo, then primary+shift+enter inserts indented line above.
	app.press("primary+z");
	@pool() {
		test::eq(ed.text(tmem), "    alpha();\n    beta();\n");
	};
	ed.select(6, 6);
	app.step();
	app.press("primary+shift+enter");
	@pool() {
		test::eq(ed.text(tmem), "    \n    alpha();\n    beta();\n");
	};
	test::eq(ed.caret(), (sz)4);

	// Transform word under caret to uppercase, then selected range to lowercase.
	app.press("primary+z");
	ed.select(6, 6);
	ws.@update(&app ; cx, w) {
		w.transform_case(cx, uppercase: true);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "    ALPHA();\n    beta();\n");
	};
	ed.select(4, 9);
	ws.@update(&app ; cx, w) {
		w.transform_case(cx, uppercase: false);
	};
	app.step();
	@pool() {
		test::eq(ed.text(tmem), "    alpha();\n    beta();\n");
	};

	// Toggle indent guides live and check settings.json serialization round-trip.
	ws.@update(&app ; cx, w) {
		w.toggle_indent_guides(cx);
	};
	app.step();
	test::eq(ws.get(&app)!!.settings.editor.show_indent_guides, false);
	test::eq(ed.show_indent_guides, false);

	@pool() {
		String saved = qbed::format_default_settings_json(tmem, &ws.get(&app)!!.settings.editor);
		test::@check(saved.contains("\"show_indent_guides\": false"));
		qbed::EditorConfig parsed = qbed::default_editor_config();
		defer parsed.free();
		List{String} warnings;
		warnings.tinit();
		test::@check(qbed::load_settings_json(saved, &parsed, &warnings));
		test::eq(warnings.len(), (sz)0);
		test::eq(parsed.show_indent_guides, false);
	};
}

fn void recent_folders_and_files_persist_and_open_from_recent_picker() @test {
	@pool() {
		path::Path root_a = qbed_test_util::unique_temp_dir("qbed_recent_a");
		path::Path root_b = qbed_test_util::unique_temp_dir("qbed_recent_b");
		path::mkdir(root_a, recursive: true)!!;
		path::mkdir(root_b, recursive: true)!!;
		defer {
			(void)path::rmtree(root_a);
			(void)path::rmtree(root_b);
		}

		String file_a = ((String)root_a.tappend("alpha.c3")!!).tcopy();
		String file_b = ((String)root_b.tappend("beta.c3")!!).tcopy();
		file::save(file_a, "fn void alpha() {}\n")!!;
		file::save(file_b, "fn void beta() {}\n")!!;
		String sess_path = ((String)root_a.tappend("session.json")!!).tcopy();

		App app;
		WorkspaceHandle ws = @open_actions_ws(&app, file_a, "fn void alpha() {}\n");
		defer app.free();

		// Open folder A, then folder B and file B, then save session.json.
		ws.@update(&app ; cx, w) {
			test::@check(w.open_folder(cx, (String)root_a));
			test::@check(w.open_folder(cx, (String)root_b));
			test::@check(w.open_file(cx, file_b));
		};
		app.step();
		test::@check(qbed::save_workspace_session(ws.get(&app)!!, &app, sess_path));

		// Reload session.json and verify MRU order for both folders and files.
		qbed::SessionData loaded;
		loaded.init();
		defer loaded.free();
		test::@check(qbed::load_session_file(&loaded, sess_path));
		test::eq(loaded.recent_folders.len(), (sz)2);
		test::@check(loaded.recent_folders[0].ends_with(qbed::file_name((String)root_b)));
		test::@check(loaded.recent_folders[1].ends_with(qbed::file_name((String)root_a)));
		test::eq(loaded.recent_files.len(), (sz)2);
		test::@check(loaded.recent_files[0].ends_with("beta.c3"));
		test::@check(loaded.recent_files[1].ends_with("alpha.c3"));

		// Open a fresh workspace seeded from `loaded`, open the Recent picker, and pick `alpha.c3`.
		App app2;
		WorkspaceHandle ws2 = @open_actions_ws(&app2, "", "");
		defer app2.free();
		ws2.get(&app2)!!.load_recent_history(&loaded);

		ws2.@update(&app2 ; cx, w) {
			w.open_recent_picker(cx);
		};
		app2.step();
		test::eq(ws2.get(&app2)!!.palette_mode, qbed::PaletteMode.RECENT);
		test::eq(ws2.get(&app2)!!.palette_recent.len(), (sz)4);

		// Filter to "alpha" and confirm.
		app2.type_text("alpha");
		app2.step();
		app2.press("enter");
		app2.step();
		test::@check(ws2.get(&app2)!!.active_path().ends_with("alpha.c3"));
		test::eq(ws2.get(&app2)!!.palette.get(&app2)!!.open, false);
	};
}
