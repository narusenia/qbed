module qbed_nav_test;
import qbui::kit::lsp, qbed, qbed::syntax, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] NAV_TEST_FONTS = {
	"Menlo",
	"Helvetica",
	"DejaVu Sans Mono",
	"DejaVu Sans",
	"Consolas",
	"Segoe UI",
};

macro WorkspaceHandle @open_nav_ws(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : NAV_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

module qbed_nav_test @test;
import qbui::kit::lsp, qbed, qbed::syntax, qbed_test_util, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path;

fn void tree_sitter_symbol_extractor_finds_c3_markdown_json_and_toml_symbols() {
	syntax::SyntaxEngine engine;
	engine.init(mem);
	defer engine.free();

	List{syntax::DocumentSymbol} syms;
	syms.init(mem);
	defer {
		syntax::free_document_symbols(&syms, mem);
		syms.free();
	}

	// C3 symbols: struct, enum, function, method, const.
	String c3_src = "module demo;\nconst int LIMIT = 10;\nstruct Point { int x; }\nenum Mode { A, B }\nfn void Point.reset(&self) {\n\tself.x = 0;\n}\nfn int helper() => 1;\n";
	syntax::SyntaxTree c3_tree;
	c3_tree.init(mem, C3);
	defer c3_tree.free();
	c3_tree.parse(&engine, c3_src);
	c3_tree.extract_symbols(c3_src, mem, &syms);

	test::@check(syms.len() >= 5, "should extract const, struct, enum, method and fn");
	bool saw_point = false;
	bool saw_method = false;
	bool saw_helper = false;
	foreach (&s : syms) {
		if (s.name == "Point" && s.kind == STRUCT) saw_point = true;
		if (s.name == "Point.reset" && s.kind == METHOD) saw_method = true;
		if (s.name == "helper" && s.kind == FUNCTION) saw_helper = true;
	}
	test::@check(saw_point && saw_method && saw_helper);

	sz inside_method = c3_src.index_of("self.x")!!;
	sz enc = syntax::find_enclosing_symbol(syms.array_view(), inside_method);
	test::@check(enc >= 0 && syms[enc].name == "Point.reset");

	// Markdown headings.
	String md_src = "# Intro\nText\n## Details\nMore text\n";
	syntax::SyntaxTree md_tree;
	md_tree.init(mem, MARKDOWN);
	defer md_tree.free();
	md_tree.parse(&engine, md_src);
	md_tree.extract_symbols(md_src, mem, &syms);
	test::eq(syms.len(), 2);
	test::eq(syms[0].name, "Intro");
	test::eq(syms[1].name, "Details");

	// JSON top-level keys.
	String json_src = `{"alpha": 1, "beta": {"nested": true}}`;
	syntax::SyntaxTree json_tree;
	json_tree.init(mem, JSON);
	defer json_tree.free();
	json_tree.parse(&engine, json_src);
	json_tree.extract_symbols(json_src, mem, &syms);
	test::eq(syms.len(), 2);
	test::eq(syms[0].name, "alpha");
	test::eq(syms[1].name, "beta");

	// TOML tables and pairs.
	String toml_src = "version = \"1.0\"\n[tools]\nc3c = \"0.8.6\"\n";
	syntax::SyntaxTree toml_tree;
	toml_tree.init(mem, TOML);
	defer toml_tree.free();
	toml_tree.parse(&engine, toml_src);
	toml_tree.extract_symbols(toml_src, mem, &syms);
	test::@check(syms.len() >= 2);
	test::eq(syms[0].name, "version");
	test::eq(syms[1].name, "tools");
}

fn void symbol_picker_breadcrumbs_and_back_forward_navigation_work() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step11_nav");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		String src = "module demo;\n\nfn void first_fn() {\n\tint x = 1;\n}\n\nfn void second_fn() {\n\tint y = 2;\n}\n";
		path::Path file_a = root.tappend("demo.c3")!!;
		file::save(file_a, src)!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_nav_test::@open_nav_ws(&app, path: (String)file_a, text: src, root_dir: (String)root);

		// Place caret inside first_fn and verify the breadcrumbs bar shows first_fn.
		sz pos1 = src.index_of("int x")!!;
		ws.get(&app)!!.active_editor().@change(&app ; kit::Editor* ed) {
			ed.select(pos1, pos1);
		};
		app.step();
		test::@check(
			qbui::find_text(app.root_tree(), "first_fn") != null,
			"breadcrumbs should display enclosing symbol"
		);

		// Open symbol picker (Cmd/Ctrl+R), filter to second_fn, and confirm.
		app.press("primary+r");
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.SYMBOLS);
		app.type_text("second_fn");
		app.press("enter");

		qbed::CaretPosition jumped = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
		test::eq(jumped.line, 7);
		test::@check(qbui::find_text(app.root_tree(), "second_fn") != null);

		// Navigate Back returns to first_fn, and Navigate Forward returns to second_fn.
		ws.@update(&app ; cx, w) {
			w.navigate_back(cx);
		};
		app.step();
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.caret(), pos1);

		ws.@update(&app ; cx, w) {
			w.navigate_forward(cx);
		};
		app.step();
		test::eq(qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!).line, 7);
	};
}

fn void multiple_definition_locations_open_definition_picker_and_jump() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step11_multidef");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path f1 = root.tappend("a.c3")!!;
		path::Path f2 = root.tappend("b.c3")!!;
		file::save(f1, "module a;\nfn void dup() {}\n")!!;
		file::save(f2, "module b;\n\nfn void dup() {}\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_nav_test::@open_nav_ws(
			&app,
			path: (String)f1,
			text: "module a;\nfn void dup() {}\n",
			root_dir: (String)root
		);

		lsp::Location[2] locs = {
			{ .uri = lsp::path_to_uri(tmem, (String)f1), .range = { .start = { 1, 0 }, .end = { 1, 10 } } },
			{ .uri = lsp::path_to_uri(tmem, (String)f2), .range = { .start = { 2, 0 }, .end = { 2, 10 } } },
		};
		ws.@update(&app ; cx, w) {
			w.handle_definition_locations(cx, locs[..]);
		};
		app.step();
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.DEFINITIONS);
		app.type_text("b.c3");
		app.press("enter");

		test::eq(ws.get(&app)!!.active_path(), (String)f2);
		test::eq(qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!).line, 3);
	};
}

fn void workspace_symbol_picker_and_quick_open_prioritization_work() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step13_ws_symbols");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path a_path = root.tappend("src/alpha.c3")!!;
		path::Path z_path = root.tappend("src/zeta.c3")!!;
		file::save(a_path, "module alpha;\nstruct AlphaConfig {\n\tint value;\n}\nfn void alpha_init() {}\n")!!;
		file::save(z_path, "module zeta;\nfn int zeta_compute(int n) => n * 2;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_nav_test::@open_nav_ws(
			&app,
			path: (String)z_path,
			text: "module zeta;\nfn int zeta_compute(int n) => n * 2;\n",
			root_dir: (String)root
		);

		// Quick Open prioritizes the currently open tab (`src/zeta.c3`) ahead of alphabetical `src/alpha.c3`.
		app.press("primary+p");
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.FILES);
		test::eq(ws.get(&app)!!.palette_files.len(), 2);
		test::eq(ws.get(&app)!!.palette_files[0].rel_path, "src/zeta.c3");
		test::eq(ws.get(&app)!!.palette.get(&app)!!.items[0].detail, "Open");
		app.press("escape");

		// Cmd/Ctrl+T indexes symbols across all workspace source files and jumps across files.
		app.press("primary+t");
		test::eq(ws.get(&app)!!.palette_mode, qbed::PaletteMode.WORKSPACE_SYMBOLS);
		test::@check(ws.get(&app)!!.palette_workspace_symbols.len() >= 3);
		app.type_text("alpha_init");
		app.press("enter");

		test::eq(ws.get(&app)!!.active_path(), (String)a_path);
		test::eq(qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!).line, 5);

		// Navigate Back returns to zeta.c3 cleanly.
		app.press("alt+[");
		test::eq(ws.get(&app)!!.active_path(), (String)z_path);
	};
}
