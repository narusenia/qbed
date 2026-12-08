module qbed_search_test;
import qbed, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path, std::thread, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] SEARCH_TEST_FONTS = {
	"Menlo",
	"Helvetica",
	"DejaVu Sans Mono",
	"DejaVu Sans",
	"Consolas",
	"Segoe UI",
};

macro WorkspaceHandle @open_search_ws(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : SEARCH_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

const Duration SEARCH_WAIT_DEADLINE = 8_000 * time::MS;

fn Element* find_text_with_substring(Element* e, String needle) {
	if (!e) return null;
	if (e.text.len && e.text.contains(needle)) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_text_with_substring(c, needle);
		if (found) return found;
	}
	return null;
}

// Run the async workspace search UI scenario inside a helper so `defer app.free()` always joins the background
// search task before the `@test` function asserts on the returned error string.
fn String run_project_search_ui_scenario(String root, String util_c3) {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_search_ws(&app, root_dir: root);

	app.press("primary+shift+f");
	if (!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_SEARCH)) {
		return "search panel did not open on primary+shift+f".copy(mem);
	}
	app.type_text("target_fn");
	app.press("enter");

	Clock start = clock::now();
	while (ws.get(&app)!!.search.searching && start.to_now().to_duration() < SEARCH_WAIT_DEADLINE) {
		if (app.needs_frame()) {
			app.step();
		} else {
			thread::sleep_ms(10);
		}
	}
	app.step();
	if (ws.get(&app)!!.search.searching) return "project search did not finish before deadline".copy(mem);
	if (ws.get(&app)!!.search.matches.len() != 3) {
		return string::format(mem, "expected 3 search matches, got %d", ws.get(&app)!!.search.matches.len());
	}

	Element* row = find_text_with_substring(app.root_tree(), "src/util.c3:3");
	if (!row) return "project search result row should render".copy(mem);
	app.click_element(row);

	if (ws.get(&app)!!.active_path() != util_c3) {
		return string::format(mem, "expected active path %s, got %s", util_c3, ws.get(&app)!!.active_path());
	}
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
	qbed::CaretPosition pos = qbed::caret_position(ed);
	if (pos.line != 3) return string::format(mem, "expected caret on line 3, got %d", pos.line);
	@pool() {
		kit::Selection sel = ed.selection();
		String selected = ed.buffer.text.copy(tmem, sel.anchor, sel.caret);
		if (selected != "target_fn") {
			return string::format(mem, "expected selected target_fn, got %s", selected);
		}
	};
	return "";
}

fn String run_replace_in_files_ui_scenario(String root, String a_c3) {
	App app;
	defer app.free();
	WorkspaceHandle ws = @open_search_ws(&app, path: a_c3, text: "fn void old_name() {}\n", root_dir: root);
	ws.get(&app)!!.search.input.@change(&app ; tf) {
		tf.set_text("old_name");
	};
	ws.get(&app)!!.search.filter_input.@change(&app ; tf) {
		tf.set_text("src/");
	};
	ws.get(&app)!!.search.replace_input.@change(&app ; tf) {
		tf.set_text("new_name");
	};
	ws.@update(&app ; cx, w) {
		w.replace_in_project(cx);
	};
	Clock start = clock::now();
	while (ws.get(&app)!!.search.searching && start.to_now().to_duration() < SEARCH_WAIT_DEADLINE) {
		if (app.needs_frame()) {
			app.step();
		} else {
			thread::sleep_ms(10);
		}
	}
	app.step();
	if (ws.get(&app)!!.search.searching) return "replace_in_project refresh search timed out".copy(mem);

	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
	@pool() {
		if (ed.text(tmem) != "fn void new_name() {}\n") {
			return string::format(mem, "active tab did not sync replacement: %s", ed.text(tmem));
		}
	};
	if (ed.modified()) return "clean tab should stay unmodified after disk replace".copy(mem);
	return "";
}

module qbed_search_test @test;
import qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path, std::thread, std::time;

fn void whole_word_find_and_replace_all_helpers_respect_boundaries_and_case() {
	String text = "foo foobar _foo foo() FOO\n";

	qbed::FindSummary sub = qbed::summarize_find_matches(text, "foo", 0, 0, case_sensitive: false, whole_word: false);
	test::eq(sub.total, 5);

	qbed::FindSummary ww = qbed::summarize_find_matches(text, "foo", 0, 0, case_sensitive: false, whole_word: true);
	test::eq(ww.total, 3);

	qbed::FindSummary ww_case = qbed::summarize_find_matches(text, "foo", 0, 0, case_sensitive: true, whole_word: true);
	test::eq(ww_case.total, 2);

	qbed::FindMatch m1 = qbed::find_match(text, "foo", 1, case_sensitive: true, forward: true, whole_word: true)!!;
	test::eq(m1.start, 16);
	test::eq(m1.end, 19);

	@pool() {
		sz count = 0;
		String replaced = qbed::replace_all_matches(
			tmem,
			text,
			"foo",
			"baz",
			case_sensitive: true,
			whole_word: true,
			count_out: &count
		);
		test::eq(count, 2);
		test::eq(replaced, "baz foobar _foo baz() FOO\n");
	};
}

fn void inline_find_and_replace_replaces_single_all_and_undoes_in_one_step() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_search_test::@open_search_ws(&app, path: "demo.c3", text: "int foo = foo_bar + foo;\n");

	// Open Find & Replace, toggle Whole Word, and search for "foo".
	app.press("primary+alt+f");
	test::@check(ws.get(&app)!!.find_open && ws.get(&app)!!.replace_open);
	app.type_text("foo");
	test::@check(qbui::find_text(app.root_tree(), "1 / 3") != null);

	Element* ww_btn = qbui::find_text(app.root_tree(), "Ab");
	test::@check(ww_btn != null);
	app.click_element(ww_btn);
	test::@check(ws.get(&app)!!.find_whole_word);
	test::@check(qbui::find_text(app.root_tree(), "1 / 2") != null);
	test::@check(ws.get(&app)!!.find_cache.valid);

	// Enter replacement text and click Replace once.
	ws.@update(&app ; cx, w) {
		w.replace_input.@change(cx ; kit::TextField* tf) {
			tf.set_text("val");
		};
	};
	app.step();
	Element* replace_btn = qbui::find_text(app.root_tree(), "Replace");
	test::@check(replace_btn != null);
	app.click_element(replace_btn);

	@pool() {
		String after_one = ws.get(&app)!!.active_editor().get(&app)!!.text(tmem);
		test::eq(after_one, "int val = foo_bar + foo;\n");
	};
	test::@check(qbui::find_text(app.root_tree(), "1 / 1") != null);

	// Replace All replaces every remaining whole-word match and undoes as a single step.
	ws.@update(&app ; cx, w) {
		w.find_input.@change(cx ; kit::TextField* tf) {
			tf.set_text("val");
		};
		w.replace_input.@change(cx ; kit::TextField* tf) {
			tf.set_text("num");
		};
	};
	app.step();
	ws.@update(&app ; cx, w) {
		w.replace_all(cx);
	};
	app.step();
	@pool() {
		String after_all = ws.get(&app)!!.active_editor().get(&app)!!.text(tmem);
		test::eq(after_all, "int num = foo_bar + foo;\n");
	};
	app.press("escape");
	app.press("primary+z");
	@pool() {
		String after_undo = ws.get(&app)!!.active_editor().get(&app)!!.text(tmem);
		test::eq(after_undo, "int val = foo_bar + foo;\n");
	};
}

fn void workspace_search_scans_files_skips_ignored_and_binary_and_opens_clicked_match() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step8_project_search");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		path::mkdir(root.tappend("build")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path main_c3 = root.tappend("src/main.c3")!!;
		path::Path util_c3 = root.tappend("src/util.c3")!!;
		path::Path bin_file = root.tappend("src/blob.bin")!!;
		path::Path build_file = root.tappend("build/ignored.c3")!!;

		file::save(main_c3, "module app;\nfn void target_fn() {}\n")!!;
		file::save(util_c3, "module util;\n// target_fn_helper\nint x = target_fn();\n")!!;
		char[6] bin_bytes = { 't', 'a', 0, 'r', 'g', 'e' };
		file::save(bin_file, bin_bytes[..])!!;
		file::save(build_file, "target_fn\n")!!;

		List{qbed::SearchMatch} matches;
		matches.init(mem);
		defer {
			qbed::free_search_matches(&matches, mem);
			matches.free();
		}
		sz matched_files = 0;
		bool truncated = false;
		qbed::search_workspace_files(
			mem,
			(String)root,
			"target_fn",
			case_sensitive: true,
			whole_word: true,
			out: &matches,
			files_with_matches_out: &matched_files,
			truncated_out: &truncated
		);
		test::eq(matches.len(), 2);
		test::eq(matched_files, 2);
		test::@check(!truncated);
		test::eq(matches[0].rel_path, "src/main.c3");
		test::eq(matches[0].line, 1);
		test::eq(matches[1].rel_path, "src/util.c3");
		test::eq(matches[1].line, 2);

		// Drive the Search dock panel UI end-to-end via Cmd/Ctrl+Shift+F.
		String failure = qbed_search_test::run_project_search_ui_scenario((String)root, (String)util_c3);
		defer if (failure.len) failure.free(mem);
		test::@check(failure.len == 0, "%s", failure);
	};
}

fn void project_search_path_filter_and_replace_in_files_work() {
	test::@check(qbed::match_path_filter("src/main.c3", ""));
	test::@check(qbed::match_path_filter("src/main.c3", "src/"));
	test::@check(!qbed::match_path_filter("test/main_test.c3", "src/"));
	test::@check(qbed::match_path_filter("src/main.c3", "*.c3, !*test*"));
	test::@check(!qbed::match_path_filter("test/main_test.c3", "*.c3, !*test*"));

	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step13_replace_in_files");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		path::mkdir(root.tappend("test")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path a_c3 = root.tappend("src/a.c3")!!;
		path::Path b_c3 = root.tappend("src/b.c3")!!;
		path::Path t_c3 = root.tappend("test/a_test.c3")!!;
		file::save(a_c3, "fn void old_name() {}\n")!!;
		file::save(b_c3, "fn void call() { old_name(); old_name(); }\n")!!;
		file::save(t_c3, "fn void keep() { old_name(); }\n")!!;

		// Filtered search skips test/ when `!test/` is given.
		List{qbed::SearchMatch} matches;
		matches.init(mem);
		defer {
			qbed::free_search_matches(&matches, mem);
			matches.free();
		}
		sz matched_files = 0;
		qbed::search_workspace_files(
			mem,
			(String)root,
			"old_name",
			case_sensitive: true,
			whole_word: true,
			out: &matches,
			files_with_matches_out: &matched_files,
			path_filter: "src/, !test/"
		);
		test::eq(matched_files, 2);

		// Replace in Files through Workspace updates open clean tab + unopened src file, while skipping excluded test/.
		String failure = qbed_search_test::run_replace_in_files_ui_scenario((String)root, (String)a_c3);
		defer if (failure.len) failure.free(mem);
		test::@check(failure.len == 0, "%s", failure);

		test::eq((String)file::load_temp(a_c3)!!, "fn void new_name() {}\n");
		test::eq((String)file::load_temp(b_c3)!!, "fn void call() { new_name(); new_name(); }\n");
		test::eq((String)file::load_temp(t_c3)!!, "fn void keep() { old_name(); }\n");
	};
}

fn void opening_search_panel_in_sidebar_or_bottom_keeps_sidebar_editor_and_status_bar_layout() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_search_layout_guard");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);
		file::save(root.tappend("demo.c3")!!, "module demo;\n")!!;

		// 1. Search docked as a tab inside the left sidebar (the layout that triggered the unclosed-div collapse).
		String sidebar_search_layout = `{"split": "row", "share": 0.22,
			"first": {"tabs": ["files", "search"], "shown": "files"},
			"second": {"split": "column", "share": 0.76,
				"first": {"tabs": ["editor"], "shown": "editor"},
				"second": {"tabs": ["problems", "output"], "shown": "problems", "hidden": ["problems", "output"]}}}`;

		App app;
		defer app.free();
		app.init(mem);
		app.set_theme(qbed::DARK_THEME, (Duration)0);
		foreach (name : qbed_search_test::SEARCH_TEST_FONTS) {
			if (@ok(app.load_system_font(name))) break;
		}
		WorkspaceHandle ws = qbed::create_workspace(
			&app,
			root_dir: (String)root,
			enable_lsp: false,
			layout_json: sidebar_search_layout
		);
		app.set_root(ws);
		app.step(1000, 640);

		// Press Cmd/Ctrl+Shift+F to open the empty Search panel in the left sidebar.
		app.press("primary+shift+f");
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_SEARCH));

		Element* empty_search = qbui::find_text(app.root_tree(), "Type a query and press Enter to search.");
		test::@check(empty_search != null, "empty search message should render");
		test::@check(
			empty_search.rect.x < 100f && empty_search.rect.y < 240f,
			"search panel should stay in left sidebar (got x=%.1f y=%.1f)",
			empty_search.rect.x,
			empty_search.rect.y
		);
		// Sidebar keeps its ~22% share (~220px in a 1000px window) rather than shrinking to ~90px.
		test::@check(
			empty_search.parent != null && empty_search.parent.rect.w >= 180f && empty_search.parent.rect.w <= 260f,
			"sidebar width collapsed (got %.1f)",
			empty_search.parent ? empty_search.parent.rect.w : 0f
		);

		// Empty editor placeholder stays in the wide right editor pane, NOT squeezed into the bottom-left sidebar.
		Element* editor_prompt = qbui::find_text(
			app.root_tree(),
			"Select a file from the sidebar or create a new file."
		);
		test::@check(editor_prompt != null, "editor empty view should render");
		test::@check(editor_prompt.rect.x > 220f, "editor area must stay to the right of the 22% sidebar");

		// Status bar ("Wrap" / "Dark") stays at the very bottom of the 640px window, NOT moved to the top.
		Element* status_wrap = qbui::find_text(app.root_tree(), "Wrap");
		test::@check(status_wrap != null, "status bar should render");
		test::@check(status_wrap.rect.y >= 600f, "status bar must stay at the bottom of the window");

		// 2. Also verify empty Output panel docked in the left sidebar preserves the exact same layout invariants.
		String sidebar_output_layout = `{"split": "row", "share": 0.22,
			"first": {"tabs": ["files", "output"], "shown": "output"},
			"second": {"tabs": ["editor"], "shown": "editor"}}`;
		ws.@update(&app ; cx, w) {
			w.clear_output(cx);
			w.dock.@change(cx ; kit::Dock* d) {
				d.load(sidebar_output_layout)!!;
			};
		};
		app.step();

		Element* empty_out = qbui::find_text(app.root_tree(), "No output yet.");
		test::@check(empty_out != null);
		Element* editor_after_out = qbui::find_text(
			app.root_tree(),
			"Select a file from the sidebar or create a new file."
		);
		test::@check(editor_after_out != null && editor_after_out.rect.x > 220f);
		Element* status_after_out = qbui::find_text(app.root_tree(), "Wrap");
		test::@check(status_after_out != null && status_after_out.rect.y >= 600f);
	};
}
