module qbed_lsp_actions_test;
import qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, qbui::kit::lsp, std::collections::list, std::io::file, std::io::path, std::time;

const String[*] TEST_FONTS = {
	"Menlo",
	"Helvetica",
	"DejaVu Sans Mono",
	"DejaVu Sans",
	"Consolas",
	"Segoe UI",
};

fn void init_test_app(App* app) {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
}

fn void apply_text_edits_to_string_handles_multiple_lines_and_same_offset_inserts() @test {
	@pool() {
		String src = "fn int foo(int a) {\n    return foo + a;\n}\n";
		lsp::TextEdit[] edits = { // Deliberately unsorted input order
			{ .range = { { 1, 11 }, { 1, 14 } }, .new_text = "bar" },
			{
				.range = { { 0, 7 }, { 0, 10 } },
				.new_text = "bar"
			}, // Two zero-width inserts at the same offset must preserve original order
			{ .range = { { 0, 0 }, { 0, 0 } }, .new_text = "// " },
			{ .range = { { 0, 0 }, { 0, 0 } }, .new_text = "renamed\n" },
		};
		String out = qbed::apply_text_edits_to_string(tmem, src, edits);
		test::eq(out, "// renamed\nfn int bar(int a) {\n    return bar + a;\n}\n");
	};
}

fn void apply_lsp_text_edits_updates_open_tab_undoably_and_closed_disk_file() @test {
	@pool() {
		path::Path tmp = qbed_test_util::unique_temp_dir("qbed_lsp_edits");
		path::mkdir(tmp, recursive: true)!!;
		defer (void)path::rmtree(tmp);

		String open_path = ((String)tmp.tappend("main.c3")!!).tcopy();
		String closed_path = ((String)tmp.tappend("helper.c3")!!).tcopy();
		String open_src = "fn int foo() {\n    return foo();\n}\n";
		String closed_src = "fn int call_it() => foo() + foo();\n";
		file::save(open_path, open_src)!!;
		file::save(closed_path, closed_src)!!;

		App app;
		init_test_app(&app);
		defer app.free();

		entity::Handle{qbed::Workspace} ws = qbed::create_workspace(
			&app,
			path: open_path,
			text: open_src,
			root_dir: (String)tmp,
			enable_lsp: false
		);
		app.set_root(ws);
		app.step(1000, 640);

		String open_uri = lsp::path_to_uri(tmem, open_path);
		String closed_uri = lsp::path_to_uri(tmem, closed_path);
		lsp::TextEdit[] edits = {
			{ .uri = open_uri, .range = { { 0, 7 }, { 0, 10 } }, .new_text = "compute" },
			{ .uri = open_uri, .range = { { 1, 11 }, { 1, 14 } }, .new_text = "compute" },
			{ .uri = closed_uri, .range = { { 0, 20 }, { 0, 23 } }, .new_text = "compute" },
			{ .uri = closed_uri, .range = { { 0, 28 }, { 0, 31 } }, .new_text = "compute" },
		};

		Cx cx = { .app = &app };
		qbed::WorkspaceEditResult res = qbed::apply_lsp_text_edits(ws.get(&app)!!, &cx, edits);
		app.step(1000, 640);

		test::eq(res.edits, (sz)4);
		test::eq(res.files, (sz)2);
		test::eq(res.failed_files, (sz)0);

		entity::Handle{kit::Editor} ed_h = ws.get(&app)!!.tabs[0].editor;
		test::eq(ed_h.get(&app)!!.text(tmem), "fn int compute() {\n    return compute();\n}\n");
		test::eq(ed_h.get(&app)!!.modified(), true);

		// A single Undo reverts every rename edit in the open tab together
		app.focus(ed_h);
		app.step(1000, 640);
		app.press("primary+z");
		app.step(1000, 640);
		test::eq(ed_h.get(&app)!!.text(tmem), open_src);

		// The closed file on disk was also updated in place
		String disk_after = (String)file::load_temp(closed_path)!!;
		test::eq(disk_after, "fn int call_it() => compute() + compute();\n");
	};
}

fn void code_action_picker_applies_selected_quick_fix_and_restores_focus() @test {
	@pool() {
		path::Path tmp = qbed_test_util::unique_temp_dir("qbed_code_action");
		path::mkdir(tmp, recursive: true)!!;
		defer (void)path::rmtree(tmp);

		String file_path = ((String)tmp.tappend("fix.c3")!!).tcopy();
		String src = "fn void main() {\n    int x = 1\n}\n";
		file::save(file_path, src)!!;

		App app;
		init_test_app(&app);
		defer app.free();

		entity::Handle{qbed::Workspace} ws = qbed::create_workspace(
			&app,
			path: file_path,
			text: src,
			root_dir: (String)tmp,
			enable_lsp: false
		);
		app.set_root(ws);
		app.step(1000, 640);

		String uri = lsp::path_to_uri(tmem, file_path);
		lsp::CodeAction a0 = { .title = "Unused action", .kind = "refactor" };
		a0.edits.tinit();
		lsp::CodeAction a1 = { .title = "Insert missing semicolon", .kind = "quickfix", .preferred = true };
		a1.edits.tinit();
		a1.edits.push({ .uri = uri, .range = { { 1, 13 }, { 1, 13 } }, .new_text = ";" });
		lsp::CodeAction[] actions = { a0, a1 };

		Cx cx = { .app = &app };
		ws.get(&app)!!.open_code_actions_picker(&cx, actions);
		app.step(1000, 640);

		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.CODE_ACTIONS);
		test::eq(ws.get(&app)!!.palette.get(&app)!!.open, true);

		// Pick the second action ("Insert missing semicolon")
		app.press("down");
		app.step(1000, 640);
		app.press("enter");
		app.step(1000, 640);

		entity::Handle{kit::Editor} ed_h = ws.get(&app)!!.tabs[0].editor;
		test::eq(ed_h.get(&app)!!.text(tmem), "fn void main() {\n    int x = 1;\n}\n");
		test::eq(ws.get(&app)!!.palette.get(&app)!!.open, false);
		test::eq(ed_h.focused(&app), true);
	};
}

fn void signature_help_highlights_active_param_renders_and_auto_dismisses() @test {
	@pool() {
		App app;
		init_test_app(&app);
		defer app.free();

		String src = "fn void main() {\n    add(1, 2);\n    int y = 0;\n}\n";
		entity::Handle{qbed::Workspace} ws = qbed::create_workspace(&app, path: "sig.c3", text: src, enable_lsp: false);
		app.set_root(ws);
		app.step(1000, 640);

		lsp::Signature sig0 = { .label = "fn int add(int lhs, int rhs)" };
		sig0.parameters.tinit();
		sig0.parameters.push("int lhs");
		sig0.parameters.push("int rhs");
		lsp::Signature sig1 = { .label = "fn double add(double lhs, double rhs)" };
		sig1.parameters.tinit();
		sig1.parameters.push("double lhs");
		sig1.parameters.push("double rhs");

		lsp::SignatureHelp help = { .active_signature = 0, .active_parameter = 1 };
		help.signatures.tinit();
		help.signatures.push(sig0);
		help.signatures.push(sig1);

		// Verify formatting and primary/underline active parameter highlight
		List{TextRun} runs;
		runs.tinit();
		Theme theme = qbed::DARK_THEME;
		String formatted = qbed::format_signature_help(tmem, &help, &theme, (FontId)0, &runs);
		test::eq(formatted, "(1/2) fn int add(int lhs, int rhs)");
		bool found_active_param = false;
		foreach (run : runs) {
			if (run.underline && run.color == theme.primary) {
				test::eq(formatted[run.start:run.end - run.start], "int rhs");
				found_active_param = true;
			}
		}
		test::@check(found_active_param, "expected active parameter highlight run");

		// Place caret on line 1 (`add(1, 2);`), show signature help, verify render & Escape dismiss
		entity::Handle{kit::Editor} ed_h = ws.get(&app)!!.tabs[0].editor;
		sz line1_start = ed_h.get(&app)!!.buffer.text.line_start(1);
		ed_h.get(&app)!!.select(line1_start + 8, line1_start + 8);
		ws.get(&app)!!.set_signature_help(&help, ws.get(&app)!!.tabs[0].id, 1);
		app.focus(ed_h);
		app.step(1000, 640);

		test::eq(ws.get(&app)!!.lsp.signature_open, true);
		app.press("escape");
		app.step(1000, 640);
		test::eq(ws.get(&app)!!.lsp.signature_open, false);

		// Re-show on line 1 and verify moving caret to line 2 auto-dismisses it
		ws.get(&app)!!.set_signature_help(&help, ws.get(&app)!!.tabs[0].id, 1);
		app.step(1000, 640);
		test::eq(ws.get(&app)!!.lsp.signature_open, true);

		sz line2_start = ed_h.get(&app)!!.buffer.text.line_start(2);
		ed_h.get(&app)!!.select(line2_start, line2_start);
		ws.notify(&app);
		app.step(1000, 640);
		test::eq(ws.get(&app)!!.lsp.signature_open, false);
	};
}
