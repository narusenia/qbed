module qbed_highlights_test;
import qbed, qbui, qbui::entity, qbui::kit, rope, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] HL_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro WorkspaceHandle @open_hl_ws(App* app, String path = "", String text = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : HL_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

fn bool has_run_with_bg(Element* e, sz byte_offset, Color expected_bg) {
	if (!e) return false;
	foreach (r : e.runs) {
		if (byte_offset >= r.start && byte_offset < r.end && r.background == expected_bg) return true;
	}
	return false;
}

module qbed_highlights_test @test;
import qbed, qbui, qbui::entity, qbui::kit, rope;

fn void bracket_matcher_skips_strings_comments_and_nested_block_comments() {
	String src = `fn void f(int a) {
	// ignored ) and }
	/* outer /* inner } */ still comment } */
	String s = "fake } and )";
	int x = arr[0];
}
`;
	rope::Buffer buf = rope::buffer(mem, src);
	defer buf.free();

	sz open_brace = src.index_of("{")!!;
	sz close_brace = src.rindex_of("}")!!;
	qbed::BracketMatch fwd = qbed::find_matching_bracket(&buf.text, open_brace);
	test::@check(fwd.found);
	test::@check(fwd.matched);
	test::eq(fwd.open_offset, open_brace);
	test::eq(fwd.match_offset, close_brace);

	// Caret immediately after the closing brace also matches backwards.
	qbed::BracketMatch back = qbed::find_matching_bracket(&buf.text, close_brace + 1);
	test::@check(back.found);
	test::@check(back.matched);
	test::eq(back.open_offset, close_brace);
	test::eq(back.match_offset, open_brace);

	// Brackets inside string literals or comments are ignored.
	sz fake_brace = src.index_of("fake }")!! + 5;
	qbed::BracketMatch in_str = qbed::find_matching_bracket(&buf.text, fake_brace);
	test::@check(!in_str.found);

	sz comment_brace = src.index_of("inner }")!! + 6;
	qbed::BracketMatch in_comment = qbed::find_matching_bracket(&buf.text, comment_brace);
	test::@check(!in_comment.found);

	// Unmatched bracket reports found=true, matched=false.
	rope::Buffer broken = rope::buffer(mem, "fn void g() {\n\tint y = 1;\n");
	defer broken.free();
	sz lonely = ((String)"fn void g() {\n\tint y = 1;\n").index_of("{")!!;
	qbed::BracketMatch unm = qbed::find_matching_bracket(&broken.text, lonely);
	test::@check(unm.found);
	test::@check(!unm.matched);
}

fn void bracket_highlight_and_ctrl_m_jump_work_end_to_end() {
	String src = "fn int demo(int n) {\n\treturn n + 1;\n}\n";
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_highlights_test::@open_hl_ws(&app, path: "demo.c3", text: src);

	sz open_brace = src.index_of("{")!!;
	sz close_brace = src.rindex_of("}")!!;

	ws.get(&app)!!.active_editor().@change(&app ; ed) {
		ed.set_caret(open_brace);
	};
	app.step();

	Element* first_line = qbui::find_text(app.root_tree(), "fn int demo(int n) {");
	Element* last_line = qbui::find_text(app.root_tree(), "}");
	test::@check(first_line != null);
	test::@check(last_line != null);
	test::@check(qbui::is_sorted(first_line.runs));
	test::@check(qbui::is_sorted(last_line.runs));
	Color match_bg = qbed::DARK_THEME.primary.alpha(55);
	test::@check(qbed_highlights_test::has_run_with_bg(first_line, open_brace, match_bg));
	test::@check(qbed_highlights_test::has_run_with_bg(last_line, 0, match_bg));

	// Ctrl+M jumps to closing brace, and a second Ctrl+M jumps back to opening brace.
	app.press("ctrl+m");
	test::eq(ws.get(&app)!!.active_editor().get(&app)!!.caret(), close_brace);
	app.press("ctrl+m");
	test::eq(ws.get(&app)!!.active_editor().get(&app)!!.caret(), open_brace);
}

fn void selection_highlights_other_occurrences_and_yields_to_find_bar() {
	String src = "int alpha = 1;\nint beta = alpha + alpha;\n";
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_highlights_test::@open_hl_ws(&app, path: "vars.c3", text: src);

	sz sel_start = src.index_of("alpha")!!;
	ws.get(&app)!!.active_editor().@change(&app ; ed) {
		ed.selections[0] = { .anchor = sel_start, .caret = sel_start + 5 };
	};
	app.step();

	Element* line1 = qbui::find_text(app.root_tree(), "int alpha = 1;");
	Element* line2 = qbui::find_text(app.root_tree(), "int beta = alpha + alpha;");
	test::@check(line1 != null);
	test::@check(line2 != null);
	test::@check(qbui::is_sorted(line2.runs));

	Color occ_bg = qbed::DARK_THEME.primary.alpha(38);
	// Primary selection itself is not double-tinted; the two occurrences on line 2 are highlighted.
	test::@check(!qbed_highlights_test::has_run_with_bg(line1, 4, occ_bg));
	test::@check(qbed_highlights_test::has_run_with_bg(line2, 11, occ_bg));
	test::@check(qbed_highlights_test::has_run_with_bg(line2, 19, occ_bg));

	// Opening the Find bar suppresses selection-occurrence tint so Find highlights stay clear.
	app.press("primary+f");
	app.step();
	Element* line2_find = qbui::find_text(app.root_tree(), "int beta = alpha + alpha;");
	test::@check(line2_find != null);
	test::@check(!qbed_highlights_test::has_run_with_bg(line2_find, 11, occ_bg));
}
