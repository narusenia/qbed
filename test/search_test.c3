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

fn Element* find_text_with_substring(Element* e, String needle) {
	if (!e) return null;
	if (e.text.len && e.text.contains(needle)) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_text_with_substring(c, needle);
		if (found) return found;
	}
	return null;
}

module qbed_search_test @test;
import qbed, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path, std::thread;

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
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step8_project_search")!!;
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
		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_search_test::@open_search_ws(&app, root_dir: (String)root);

		app.press("primary+shift+f");
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_SEARCH));
		app.type_text("target_fn");
		app.press("enter");

		for (int i = 0; i < 100 && ws.get(&app)!!.search.searching; i++) {
			thread::sleep_ms(5);
			app.step();
		}
		app.step();
		test::@check(!ws.get(&app)!!.search.searching);
		test::eq(ws.get(&app)!!.search.matches.len(), 3);

		Element* row = qbed_search_test::find_text_with_substring(app.root_tree(), "src/util.c3:3");
		test::@check(row != null, "project search result row should render");
		app.click_element(row);

		test::eq(ws.get(&app)!!.active_path(), (String)util_c3);
		kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
		qbed::CaretPosition pos = qbed::caret_position(ed);
		test::eq(pos.line, 3);
		@pool() {
			kit::Selection sel = ed.selection();
			String selected = ed.buffer.text.copy(tmem, sel.anchor, sel.caret);
			test::eq(selected, "target_fn");
		};
	};
}
