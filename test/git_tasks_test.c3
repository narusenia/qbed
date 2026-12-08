module qbed_git_tasks_test;
import qbui::kit::lsp, qbed, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] GT_TEST_FONTS = {
	"Menlo",
	"Helvetica",
	"DejaVu Sans Mono",
	"DejaVu Sans",
	"Consolas",
	"Segoe UI",
};

macro WorkspaceHandle @open_gt_ws(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : GT_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

module qbed_git_tasks_test @test;
import qbui::kit::lsp, qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path;

fn void unified_diff_and_output_location_parsers_handle_hunks_and_paths() {
	List{qbed::GitLineMark} marks;
	marks.init(mem);
	defer marks.free();

	String diff = "--- a/src/a.c3\n+++ b/src/a.c3\n@@ -2,0 +3,2 @@\n+line3\n+line4\n@@ -10,2 +12,3 @@\n-old1\n-old2\n+new1\n+new2\n+new3\n@@ -20 +22,0 @@\n-gone\n";
	qbed::parse_unified_diff_hunks(diff, &marks);
	test::eq(qbed::git_line_state_at(&marks, 2), qbed::GitLineState.ADDED);
	test::eq(qbed::git_line_state_at(&marks, 3), qbed::GitLineState.ADDED);
	test::eq(qbed::git_line_state_at(&marks, 11), qbed::GitLineState.MODIFIED);
	test::eq(qbed::git_line_state_at(&marks, 12), qbed::GitLineState.MODIFIED);
	test::eq(qbed::git_line_state_at(&marks, 13), qbed::GitLineState.ADDED);
	test::eq(qbed::git_line_state_at(&marks, 21), qbed::GitLineState.DELETED);
	test::eq(qbed::git_line_state_at(&marks, 0), qbed::GitLineState.NONE);

	String p;
	sz ln = 0;
	sz col = 0;
	test::@check(qbed::parse_output_location("  [ERROR] src/settings.c3:458:25", &p, &ln, &col));
	test::eq(p, "src/settings.c3");
	test::eq(ln, 458);
	test::eq(col, 25);

	test::@check(qbed::parse_output_location("Test failed ( test/qbed_test.c3:70 )", &p, &ln, &col));
	test::eq(p, "test/qbed_test.c3");
	test::eq(ln, 70);
	test::eq(col, 1);

	test::@check(!qbed::parse_output_location("plain message without location", &p, &ln, &col));
	test::@check(!qbed::parse_output_location("https://example.com:8080/page", &p, &ln, &col));

	String rel;
	qbed::GitFileStatus st;
	test::@check(qbed::parse_git_porcelain_line(" M src/main.c3", &rel, &st));
	test::eq(rel, "src/main.c3");
	test::eq(st, qbed::GitFileStatus.MODIFIED);
	test::@check(qbed::parse_git_porcelain_line("?? src/new.c3", &rel, &st));
	test::eq(rel, "src/new.c3");
	test::eq(st, qbed::GitFileStatus.UNTRACKED);
	test::@check(qbed::parse_git_porcelain_line("R  src/old.c3 -> src/renamed.c3", &rel, &st));
	test::eq(rel, "src/renamed.c3");
	test::eq(st, qbed::GitFileStatus.RENAMED);
	test::@check(!qbed::parse_git_porcelain_line("", &rel, &st));
}

fn void output_panel_jumps_on_clickable_lines_and_clears_cleanly() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step12_output_jump");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path f = root.tappend("src/app.c3")!!;
		file::save(f, "module app;\nfn void main() {\n\tint x = 42;\n}\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_git_tasks_test::@open_gt_ws(&app, root_dir: (String)root);

		ws.get(&app)!!.append_output("  [ERROR] src/app.c3:3:6 unexpected token");
		app.press("primary+shift+j");
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_OUTPUT));
		test::eq(ws.get(&app)!!.output_lines.len(), 1);

		ws.@update(&app ; cx, w) {
			w.open_output_line(cx, 0);
		};
		app.step();
		test::eq(ws.get(&app)!!.active_path(), (String)f);
		test::eq(qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!).line, 3);

		ws.@update(&app ; cx, w) {
			w.clear_output(cx);
		};
		app.step();
		test::eq(ws.get(&app)!!.output_lines.len(), 0);
		test::eq(ws.get(&app)!!.output.len(), 0);
	};
}

fn void problems_filters_and_tab_qol_commands_work() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step12_qol");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path a = root.tappend("a.c3")!!;
		path::Path b = root.tappend("b.c3")!!;
		path::Path c = root.tappend("c.c3")!!;
		file::save(a, "module a;\n")!!;
		file::save(b, "module b;\n")!!;
		file::save(c, "module c;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_git_tasks_test::@open_gt_ws(
			&app,
			path: (String)a,
			text: "module a;\n",
			root_dir: (String)root
		);
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, (String)b));
			test::@check(w.open_file(cx, (String)c));
		};
		app.step();
		test::eq(ws.get(&app)!!.tabs.len(), 3);

		// Inject a warning in a.c3 and an error in c.c3, then verify Problems panel filters.
		ws.get(
			&app
		)!!.tabs[0].syntax.diagnostics.push(
			{ .range = { .start = { 0, 0 }, .end = { 0, 6 } }, .severity = WARNING, .message = "warn in a".copy(mem) }
		);
		ws.get(
			&app
		)!!.tabs[2].syntax.diagnostics.push(
			{ .range = { .start = { 0, 0 }, .end = { 0, 6 } }, .severity = ERROR, .message = "err in c".copy(mem) }
		);
		app.press("primary+j");
		test::@check(qbui::find_text(app.root_tree(), "warn in a") != null);
		test::@check(qbui::find_text(app.root_tree(), "err in c") != null);

		ws.@update(&app ; cx, w) {
			w.set_problems_filter(cx, ERRORS_ONLY);
		};
		app.step();
		test::@check(qbui::find_text(app.root_tree(), "warn in a") == null);
		test::@check(qbui::find_text(app.root_tree(), "err in c") != null);

		// Modify b.c3 and c.c3, then Save All writes both cleanly.
		ws.@update(&app ; cx, w) {
			w.select_tab(cx, 1);
		};
		app.step();
		app.type_text("// b ");
		ws.@update(&app ; cx, w) {
			w.select_tab(cx, 2);
		};
		app.step();
		app.type_text("// c ");
		ws.@update(&app ; cx, w) {
			w.save_all(cx);
		};
		app.step();
		test::@check(!ws.get(&app)!!.tabs[1].editor.get(&app)!!.modified());
		test::@check(!ws.get(&app)!!.tabs[2].editor.get(&app)!!.modified());
		test::@check(((String)file::load_temp((String)b)!!).contains("// b "));
		test::@check(((String)file::load_temp((String)c)!!).contains("// c "));

		// Close Other Tabs closes clean non-active tabs (a.c3 and b.c3), keeping c.c3 open.
		ws.@update(&app ; cx, w) {
			w.close_other_tabs(cx);
		};
		app.step();
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active_path(), (String)c);

		// Close All Tabs closes the last clean tab.
		ws.@update(&app ; cx, w) {
			w.close_all_tabs(cx);
		};
		app.step();
		test::eq(ws.get(&app)!!.tabs.len(), 0);
	};
}
