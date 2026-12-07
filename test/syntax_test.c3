module qbed_syntax_test;
import qbed, qbed::syntax, qbed::ts, qbui, qbui::kit, qbui::entity, std::collections::list, std::io::file, std::io::path, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] SYNTAX_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro void @step_app(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 1000, 640, tmem, &app.fonts);
	};
}

macro WorkspaceHandle @open_ws(App* app, String path = "", String text = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : SYNTAX_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.set_focus(ed.index, ed.generation);
	@step_app(app);
	return ws;
}

fn syntax::TokenKind kind_at(List{syntax::TokenSpan}* spans, sz offset) {
	foreach (s : *spans) {
		if (offset >= s.start && offset < s.end) return s.kind;
	}
	return PLAIN;
}

fn Color run_color_at(TextRun[] runs, sz offset) {
	foreach (r : runs) {
		if (offset >= r.start && offset < r.end) return r.color;
	}
	return { };
}

fn Element* find_styled_line(Element* e, String target, sz* skip) {
	if (!e) return null;
	if (e.text == target) {
		if (*skip == 0) return e;
		(*skip)--;
	}
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_styled_line(c, target, skip);
		if (found) return found;
	}
	return null;
}

fn void verify_source_file_highlights(
	syntax::SyntaxEngine* engine,
	String file_path,
	syntax::Language lang,
	sz min_runs = 10,
	bool check_no_errors = false
) {
	@pool() {
		char[] data = file::load_temp(file_path)!!;
		String text = (String)data;
		syntax::SyntaxTree tree;
		tree.init(mem, lang);
		defer tree.free();
		tree.parse(engine, text);
		test::@check(tree.primary != null, "failed to parse %s", file_path);
		if (check_no_errors) {
			test::@check(!ts::node_has_error(ts::tree_root_node(tree.primary)), "parse error in %s", file_path);
		}

		syntax::SyntaxPalette palette = qbed::DARK_SYNTAX;
		sz line_start = 0;
		sz total_runs = 0;
		for (sz i = 0; i <= text.len; i++) {
			if (i < text.len && text[i] != '\n') continue;
			sz line_end = i;
			sz line_len = line_end - line_start;
			List{TextRun} runs;
			runs.tinit();
			tree.highlight_range(engine, line_start, line_end, &palette, &runs);
			TextRun[] slice = runs.array_view();
			test::@check(qbui::is_sorted(slice), "unsorted runs in %s at byte %d", file_path, line_start);
			foreach (r : slice) {
				test::@check(r.start >= 0 && r.end > r.start && r.end <= line_len, "bad run range in %s", file_path);
				test::@check(r.color.a == 255, "transparent run in %s", file_path);
			}
			total_runs += slice.len;
			line_start = i + 1;
		}
		test::gt(total_runs, min_runs);
	};
}

module qbed_syntax_test @test;
import qbed, qbed::syntax, qbui, qbui::kit, qbui::entity, std::collections::list, std::io::file, std::io::path, std::time;

fn void language_detection_recognizes_c3_markdown_json_toml_and_c3ro_lock() {
	test::eq(syntax::language_for_path("src/main.c3"), syntax::Language.C3);
	test::eq(syntax::language_for_path("include/api.c3i"), syntax::Language.C3);
	test::eq(syntax::language_for_path("TEST.C3T"), syntax::Language.C3);
	test::eq(syntax::language_for_path("docs/roadmap.md"), syntax::Language.MARKDOWN);
	test::eq(syntax::language_for_path("README.MARKDOWN"), syntax::Language.MARKDOWN);
	test::eq(syntax::language_for_path("c3ro.json"), syntax::Language.JSON);
	test::eq(syntax::language_for_path("config.jsonc"), syntax::Language.JSON);
	test::eq(syntax::language_for_path("path/to/c3ro.lock"), syntax::Language.JSON);
	test::eq(syntax::language_for_path("mise.toml"), syntax::Language.TOML);
	test::eq(syntax::language_for_path("notes.txt"), syntax::Language.PLAIN);
	test::eq(syntax::language_for_path(""), syntax::Language.PLAIN);
	test::eq(syntax::language_for_path("Makefile"), syntax::Language.PLAIN);
}

fn void c3_highlights_declarations_comments_doc_comments_strings_and_nested_block_comments() {
	String code = "// line comment\n"
		"module demo;\n"
		"excuse BAD_INPUT;\n"
		"/* outer\n"
		"   /* nested */\n"
		"   still comment: fn int fake() {}\n"
		"*/\n"
		"<* Doc line\n"
		" @param count : \"items\"\n"
		"*>\n"
		"fn int add(int count) @private {\n"
		"    String msg = \"hi\\n\";\n"
		"    return count + 42;\n"
		"}\n";

	syntax::SyntaxEngine engine;
	engine.init(mem);
	defer engine.free();

	syntax::SyntaxTree tree;
	tree.init(mem, C3);
	defer tree.free();
	tree.parse(&engine, code);
	test::@check(tree.primary != null);

	@pool() {
		List{syntax::TokenSpan} spans;
		spans.tinit();
		tree.highlight_tokens(&engine, 0, code.len, &spans);

		// line comment
		test::eq(qbed_syntax_test::kind_at(&spans, 0), syntax::TokenKind.COMMENT);
		// `module` keyword and `demo` module name
		sz mod_at = code.index_of("module")!!;
		test::eq(qbed_syntax_test::kind_at(&spans, mod_at), syntax::TokenKind.KEYWORD);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("demo")!!), syntax::TokenKind.MODULE);
		// C3 0.8 `excuse` keyword and UPPER_CASE constant/fault
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("excuse")!!), syntax::TokenKind.KEYWORD);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("BAD_INPUT")!!), syntax::TokenKind.CONSTANT);
		// nested multi-line block comment keeps `fn int fake()` as COMMENT
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("/* outer")!!), syntax::TokenKind.COMMENT);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("/* nested")!!), syntax::TokenKind.COMMENT);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("fn int fake")!!), syntax::TokenKind.COMMENT);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("fake")!!), syntax::TokenKind.COMMENT);
		// doc comment, @param attribute, and description stay properly classified
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("Doc line")!!), syntax::TokenKind.DOC_COMMENT);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("@param")!!), syntax::TokenKind.ATTRIBUTE);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("\"items\"")!!), syntax::TokenKind.DOC_COMMENT);
		// function definition, built-in type, attribute, string, escape, number
		sz fn_at = code.index_of("fn int add")!!;
		test::eq(qbed_syntax_test::kind_at(&spans, fn_at), syntax::TokenKind.KEYWORD);
		test::eq(qbed_syntax_test::kind_at(&spans, fn_at + 3), syntax::TokenKind.TYPE);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("add(")!!), syntax::TokenKind.FUNCTION);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("@private")!!), syntax::TokenKind.ATTRIBUTE);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("String")!!), syntax::TokenKind.TYPE);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("\"hi")!!), syntax::TokenKind.STRING);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("\\n")!!), syntax::TokenKind.ESCAPE);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("return")!!), syntax::TokenKind.KEYWORD);
		test::eq(qbed_syntax_test::kind_at(&spans, code.index_of("42")!!), syntax::TokenKind.NUMBER);
	};
}

fn void c3_highlights_qbed_and_qbui_source_files_without_overlapping_runs() {
	syntax::SyntaxEngine engine;
	engine.init(mem);
	defer engine.free();

	String[*] files = {
		"src/main.c3",
		"src/workspace.c3",
		"src/theme.c3",
		"src/commands.c3",
		"src/syntax/syntax.c3",
		"../qbui/libs/kit/src/editor.c3",
		"../qbui/libs/core/src/app.c3",
	};
	foreach (f : files) {
		qbed_syntax_test::verify_source_file_highlights(&engine, f, C3, min_runs: 50, check_no_errors: true);
	}
}

fn void markdown_highlights_blocks_inline_spans_links_and_injected_c3_fences() {
	String md = "# Title\n\n"
		"A **bold** and *italic* `code` [link](https://example.com).\n\n"
		"- item one\n"
		"> quote\n\n"
		"```c3\n"
		"fn void demo() {\n"
		"    /* block */\n"
		"}\n"
		"```\n";

	syntax::SyntaxEngine engine;
	engine.init(mem);
	defer engine.free();

	syntax::SyntaxTree tree;
	tree.init(mem, MARKDOWN);
	defer tree.free();
	tree.parse(&engine, md);
	test::@check(tree.primary != null);
	test::@check(tree.inline_tree != null);
	test::eq(tree.injections.len(), 1);

	@pool() {
		List{syntax::TokenSpan} spans;
		spans.tinit();
		tree.highlight_tokens(&engine, 0, md.len, &spans);

		test::eq(qbed_syntax_test::kind_at(&spans, 0), syntax::TokenKind.PUNCTUATION);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("Title")!!), syntax::TokenKind.HEADING);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("bold")!!), syntax::TokenKind.STRONG);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("italic")!!), syntax::TokenKind.EMPHASIS);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("code")!!), syntax::TokenKind.STRING);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("link")!!), syntax::TokenKind.LINK);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("https://")!!), syntax::TokenKind.LINK);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("- item")!!), syntax::TokenKind.PUNCTUATION);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("> quote")!!), syntax::TokenKind.PUNCTUATION);
		// injected C3 fenced code block gets real C3 tokens
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("fn void")!!), syntax::TokenKind.KEYWORD);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("void")!!), syntax::TokenKind.TYPE);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("demo")!!), syntax::TokenKind.FUNCTION);
		test::eq(qbed_syntax_test::kind_at(&spans, md.index_of("/* block */")!!), syntax::TokenKind.COMMENT);
	};

	qbed_syntax_test::verify_source_file_highlights(&engine, "docs/roadmap.md", MARKDOWN, min_runs: 10);
	qbed_syntax_test::verify_source_file_highlights(&engine, "AGENTS.md", MARKDOWN, min_runs: 30);
}

fn void json_highlights_keys_strings_escapes_numbers_and_constants() {
	String doc = "{\n"
		"  \"name\": \"qbed\\n\",\n"
		"  \"version\": 42,\n"
		"  \"enabled\": true,\n"
		"  \"extra\": null\n"
		"}\n";

	syntax::SyntaxEngine engine;
	engine.init(mem);
	defer engine.free();

	syntax::SyntaxTree tree;
	tree.init(mem, JSON);
	defer tree.free();
	tree.parse(&engine, doc);

	@pool() {
		List{syntax::TokenSpan} spans;
		spans.tinit();
		tree.highlight_tokens(&engine, 0, doc.len, &spans);

		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("\"name\"")!!), syntax::TokenKind.PROPERTY);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("\"qbed")!!), syntax::TokenKind.STRING);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("\\n")!!), syntax::TokenKind.ESCAPE);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("42")!!), syntax::TokenKind.NUMBER);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("true")!!), syntax::TokenKind.CONSTANT);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("null")!!), syntax::TokenKind.CONSTANT);
	};

	qbed_syntax_test::verify_source_file_highlights(&engine, "c3ro.json", JSON);
	qbed_syntax_test::verify_source_file_highlights(&engine, "project.json", JSON);
}

fn void toml_highlights_tables_keys_strings_numbers_booleans_and_comments() {
	String doc = "# config\n"
		"[tasks.test]\n"
		"description = \"run tests\"\n"
		"count = 10\n"
		"enabled = false\n"
		"multi = \"\"\"\n"
		"line two\n"
		"\"\"\"\n";

	syntax::SyntaxEngine engine;
	engine.init(mem);
	defer engine.free();

	syntax::SyntaxTree tree;
	tree.init(mem, TOML);
	defer tree.free();
	tree.parse(&engine, doc);

	@pool() {
		List{syntax::TokenSpan} spans;
		spans.tinit();
		tree.highlight_tokens(&engine, 0, doc.len, &spans);

		test::eq(qbed_syntax_test::kind_at(&spans, 0), syntax::TokenKind.COMMENT);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("tasks")!!), syntax::TokenKind.TYPE);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("description")!!), syntax::TokenKind.PROPERTY);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("= \"run")!!), syntax::TokenKind.OPERATOR);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("\"run tests\"")!!), syntax::TokenKind.STRING);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("10")!!), syntax::TokenKind.NUMBER);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("false")!!), syntax::TokenKind.CONSTANT);
		test::eq(qbed_syntax_test::kind_at(&spans, doc.index_of("line two")!!), syntax::TokenKind.STRING);
	};

	qbed_syntax_test::verify_source_file_highlights(&engine, "mise.toml", TOML);
}

fn void workspace_editor_renders_multiline_block_comments_theme_switches_and_edits() {
	String source = "int x = 1;\n" "/*\n" "int x = 1;\n" "*/\n" "fn void go() {}\n";

	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_syntax_test::@open_ws(&app, path: "sample.c3", text: source);

	// line 0 (`int x = 1;`) is real code; line 2 (`int x = 1;`, identical text!) is inside a multi-line block comment
	sz skip0 = 0;
	Element* code_line = qbed_syntax_test::find_styled_line(app.root_tree(), "int x = 1;", &skip0);
	sz skip1 = 1;
	Element* comment_line = qbed_syntax_test::find_styled_line(app.root_tree(), "int x = 1;", &skip1);
	test::@check(code_line != null && comment_line != null);
	test::eq(qbed_syntax_test::run_color_at(code_line.runs, 0), qbed::DARK_SYNTAX.type);
	test::eq(qbed_syntax_test::run_color_at(code_line.runs, 8), qbed::DARK_SYNTAX.number);
	test::eq(qbed_syntax_test::run_color_at(comment_line.runs, 0), qbed::DARK_SYNTAX.comment);
	test::eq(qbed_syntax_test::run_color_at(comment_line.runs, 8), qbed::DARK_SYNTAX.comment);

	// switching to LIGHT_THEME updates syntax colors in the same frame
	app.set_theme(qbed::LIGHT_THEME, (Duration)0);
	qbed_syntax_test::@step_app(&app);
	skip0 = 0;
	code_line = qbed_syntax_test::find_styled_line(app.root_tree(), "int x = 1;", &skip0);
	skip1 = 1;
	comment_line = qbed_syntax_test::find_styled_line(app.root_tree(), "int x = 1;", &skip1);
	test::eq(qbed_syntax_test::run_color_at(code_line.runs, 0), qbed::LIGHT_SYNTAX.type);
	test::eq(qbed_syntax_test::run_color_at(comment_line.runs, 0), qbed::LIGHT_SYNTAX.comment);

	// typing `/* ` at the start of line 0 turns line 0 into a block comment immediately
	app.text({ .kind = TEXT, .text = "/* " });
	qbed_syntax_test::@step_app(&app);
	skip0 = 0;
	Element* commented = qbed_syntax_test::find_styled_line(app.root_tree(), "/* int x = 1;", &skip0);
	test::@check(commented != null);
	test::eq(qbed_syntax_test::run_color_at(commented.runs, 3), qbed::LIGHT_SYNTAX.comment);

	// IME composition on a highlighted line keeps runs sorted and within bounds
	app.text({ .kind = COMPOSE, .text = "かな", .selection_start = -1 });
	qbed_syntax_test::@step_app(&app);
	skip0 = 0;
	Element* composed = qbed_syntax_test::find_styled_line(app.root_tree(), "/* かなint x = 1;", &skip0);
	test::@check(composed != null);
	test::@check(qbui::is_sorted(composed.runs));
	foreach (r : composed.runs) {
		test::@check(r.start >= 0 && r.end <= composed.text.len);
	}
}

fn void scrolled_editor_and_multiple_tabs_keep_accurate_syntax_highlighting() {
	DString big;
	big.init(mem);
	defer big.free();
	for (int i = 0; i < 40; i++) {
		big.appendf("int before_%d = %d;\n", i, i);
	}
	big.append("/*\n");
	for (int i = 0; i < 20; i++) {
		big.appendf("int inside_%d = %d;\n", i, i);
	}
	big.append("*/\n");
	big.append("int after_comment = 99;\n");

	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_syntax_test::@open_ws(&app, path: "long.c3", text: big.str_view());

	// scroll down into the multi-line block comment region
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
	ed.scroll.y = ed.row_height * 45;
	(void)ws.get(&app)!!.active_editor().notify(&app);
	qbed_syntax_test::@step_app(&app);

	sz skip = 0;
	Element* inside = qbed_syntax_test::find_styled_line(app.root_tree(), "int inside_10 = 10;", &skip);
	test::@check(inside != null, "scrolled block-comment line not visible");
	test::eq(qbed_syntax_test::run_color_at(inside.runs, 0), qbed::DARK_SYNTAX.comment);

	skip = 0;
	Element* after = qbed_syntax_test::find_styled_line(app.root_tree(), "int after_comment = 99;", &skip);
	test::@check(after != null, "line after block comment not visible");
	test::eq(qbed_syntax_test::run_color_at(after.runs, 0), qbed::DARK_SYNTAX.type);
	test::eq(qbed_syntax_test::run_color_at(after.runs, 20), qbed::DARK_SYNTAX.number);

	// open a second tab (JSON) and switch themes so both tabs re-render in the same frame
	@pool() {
		path::Path tmp = path::temp_directory(tmem)!!.tappend("qbed_step4_multi.json")!!;
		file::save(tmp, "{\n  \"key\": 123\n}\n")!!;
		defer (void)file::delete(tmp);

		Cx cx = { .app = &app, .entity = ws.index };
		test::@check(ws.get(&app)!!.open_file(&cx, tmp));
		qbed_syntax_test::@step_app(&app);

		app.set_theme(qbed::LIGHT_THEME, (Duration)0);
		qbed_syntax_test::@step_app(&app);

		skip = 0;
		Element* json_line = qbed_syntax_test::find_styled_line(app.root_tree(), "  \"key\": 123", &skip);
		test::@check(json_line != null);
		test::eq(qbed_syntax_test::run_color_at(json_line.runs, 2), qbed::LIGHT_SYNTAX.property);
		test::eq(qbed_syntax_test::run_color_at(json_line.runs, 9), qbed::LIGHT_SYNTAX.number);
	};
}

fn void saving_untitled_tab_with_extension_enables_syntax_highlighting() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_syntax_test::@open_ws(&app, text: "key = \"value\"\n");
	test::eq(ws.get(&app)!!.active_tab().syntax.tree.language, syntax::Language.PLAIN);

	@pool() {
		path::Path tmp = path::temp_directory(tmem)!!.tappend("qbed_step4_save_as.toml")!!;
		defer (void)file::delete(tmp);
		Cx cx = { .app = &app, .entity = ws.index };
		test::@check(ws.get(&app)!!.save_to(&cx, tmp));
		qbed_syntax_test::@step_app(&app);

		test::eq(ws.get(&app)!!.active_tab().syntax.tree.language, syntax::Language.TOML);
		sz skip = 0;
		Element* toml_line = qbed_syntax_test::find_styled_line(app.root_tree(), "key = \"value\"", &skip);
		test::@check(toml_line != null);
		test::eq(qbed_syntax_test::run_color_at(toml_line.runs, 0), qbed::DARK_SYNTAX.property);
		test::eq(qbed_syntax_test::run_color_at(toml_line.runs, 6), qbed::DARK_SYNTAX.string);
	};
}

fn void incremental_edits_undo_redo_multicaret_and_set_text_update_syntax_tree() {
	String source = "int a = 1;\nint b = 2;\n";

	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_syntax_test::@open_ws(&app, path: "inc.c3", text: source);
	kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;

	// insert `/* ` at start of line 0 -> turns both lines into a block comment via on_change + ts_tree_edit
	app.text({ .kind = TEXT, .text = "/* " });
	qbed_syntax_test::@step_app(&app);
	sz skip = 0;
	Element* line1 = qbed_syntax_test::find_styled_line(app.root_tree(), "int b = 2;", &skip);
	test::@check(line1 != null);
	test::eq(qbed_syntax_test::run_color_at(line1.runs, 0), qbed::DARK_SYNTAX.comment);

	// undo reverts line 1 back to normal C3 code
	Cx ed_cx = { .app = &app, .entity = ws.get(&app)!!.active_editor().index };
	ed.act(&ed_cx, UNDO);
	(void)ws.get(&app)!!.active_editor().notify(&app);
	qbed_syntax_test::@step_app(&app);
	skip = 0;
	line1 = qbed_syntax_test::find_styled_line(app.root_tree(), "int b = 2;", &skip);
	test::@check(line1 != null);
	test::eq(qbed_syntax_test::run_color_at(line1.runs, 0), qbed::DARK_SYNTAX.type);
	test::eq(qbed_syntax_test::run_color_at(line1.runs, 8), qbed::DARK_SYNTAX.number);

	// redo restores the block comment
	ed.act(&ed_cx, REDO);
	(void)ws.get(&app)!!.active_editor().notify(&app);
	qbed_syntax_test::@step_app(&app);
	skip = 0;
	line1 = qbed_syntax_test::find_styled_line(app.root_tree(), "int b = 2;", &skip);
	test::@check(line1 != null);
	test::eq(qbed_syntax_test::run_color_at(line1.runs, 0), qbed::DARK_SYNTAX.comment);

	// set_text notifies on_change and reparses the replacement text
	ed.set_text("fn void ok() {}\nint c = 3;\n");
	(void)ws.get(&app)!!.active_editor().notify(&app);
	qbed_syntax_test::@step_app(&app);
	skip = 0;
	Element* fn_line = qbed_syntax_test::find_styled_line(app.root_tree(), "fn void ok() {}", &skip);
	test::@check(fn_line != null);
	test::eq(qbed_syntax_test::run_color_at(fn_line.runs, 0), qbed::DARK_SYNTAX.keyword);
	test::eq(qbed_syntax_test::run_color_at(fn_line.runs, 3), qbed::DARK_SYNTAX.type);
	test::eq(qbed_syntax_test::run_color_at(fn_line.runs, 8), qbed::DARK_SYNTAX.function);

	// multi-caret edit fires two on_change edits before a single incremental reparse
	ed.set_caret(0);
	ed.add_caret(16);
	app.text({ .kind = TEXT, .text = "// " });
	qbed_syntax_test::@step_app(&app);
	skip = 0;
	Element* c0 = qbed_syntax_test::find_styled_line(app.root_tree(), "// fn void ok() {}", &skip);
	skip = 0;
	Element* c1 = qbed_syntax_test::find_styled_line(app.root_tree(), "// int c = 3;", &skip);
	test::@check(c0 != null && c1 != null);
	test::eq(qbed_syntax_test::run_color_at(c0.runs, 3), qbed::DARK_SYNTAX.comment);
	test::eq(qbed_syntax_test::run_color_at(c1.runs, 3), qbed::DARK_SYNTAX.comment);
}
