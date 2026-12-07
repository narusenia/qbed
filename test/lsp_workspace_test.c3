module qbed_lsp_test;
import kit_candidates::lsp, qbed, qbui, qbui::entity, qbui::kit, rope, std::io::file, std::io::path, std::os::env, std::thread, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] LSP_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro void @step_lsp(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 1000, 640, tmem, &app.fonts);
	};
}

macro WorkspaceHandle @open_lsp_ws(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : LSP_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: true);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.set_focus(ed.index, ed.generation);
	@step_lsp(app);
	return ws;
}

fn void pump_tasks(App* app) {
	@step_lsp(app);
	if (app.needs_frame()) @step_lsp(app);
}

fn bool wait_for_lsp_ready(App* app, WorkspaceHandle ws) {
	for (int i = 0; i < 150; i++) {
		pump_tasks(app);
		qbed::Workspace* w = ws.get(app)!!;
		if (w.lsp.client && w.lsp.client.is_ready()) return true;
		if (w.lsp.start_failed) return false;
		thread::sleep_ms(20);
	}
	return false;
}

fn void press_key(App* app, Key key, Modifiers mods = { }) {
	app.key({ .kind = KEY_DOWN, .key = key, .mods = mods });
	app.key({ .kind = KEY_UP, .key = key, .mods = mods });
	@step_lsp(app);
}

fn Element* find_text_containing(Element* e, String needle) {
	if (!e) return null;
	if (e.text.len && e.text.contains(needle)) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_text_containing(c, needle);
		if (found) return found;
	}
	return null;
}

fn Element* find_underlined_line(Element* e, String needle, Color color) {
	if (!e) return null;
	if (e.text.contains(needle) && e.runs.len > 0) {
		foreach (r : e.runs) {
			if (r.wavy && r.underline_color == color && r.background.a == 0) return e;
		}
	}
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_underlined_line(c, needle, color);
		if (found) return found;
	}
	return null;
}

fn Element* find_exact_text(Element* e, String text) {
	if (!e) return null;
	if (e.text == text) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_exact_text(c, text);
		if (found) return found;
	}
	return null;
}

fn Element* find_gutter_icon_on_row(Element* e, Element* line_number, float row_height) {
	if (!e || !line_number) return null;
	if (e.icon && e.rect.w > 0 && e.rect.w <= qbed::DIAGNOSTIC_GUTTER_WIDTH
		&& e.rect.x + e.rect.w <= line_number.rect.x + 1
		&& e.rect.y >= line_number.rect.y - 2
		&& e.rect.y < line_number.rect.y + row_height) {
		return e;
	}
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_gutter_icon_on_row(c, line_number, row_height);
		if (found) return found;
	}
	return null;
}

module qbed_lsp_test @test;
import kit_candidates::lsp, qbed, qbui, qbui::entity, qbui::kit, rope, std::io::file, std::io::path, std::os::env, std::thread, std::time;

fn void completion_kind_icons_map_lsp_symbol_kinds() {
	test::eq(qbed::completion_kind_icon(3).svg, qbui::icon(Lucide.SQUARE_FUNCTION).svg);
	test::eq(qbed::completion_kind_icon(6).svg, qbui::icon(Lucide.VARIABLE).svg);
	test::eq(qbed::completion_kind_icon(22).svg, qbui::icon(Lucide.BOX).svg);
	test::eq(qbed::completion_kind_icon(9).svg, qbui::icon(Lucide.PACKAGE).svg);
	test::eq(qbed::completion_kind_icon(14).svg, qbui::icon(Lucide.KEY).svg);
	test::eq(qbed::completion_kind_icon(21).svg, qbui::icon(Lucide.HASH).svg);
	test::eq(qbed::completion_kind_icon(13).svg, qbui::icon(Lucide.LIST).svg);
	test::eq(qbed::completion_kind_icon(5).svg, qbui::icon(Lucide.TAG).svg);
	test::@check(qbed::completion_kind_icon(0).is_empty());
}

fn void lsp_position_and_canonical_key_helpers_round_trip() {
	rope::Buffer buf = rope::buffer(mem, "fn a()\n\u3042\U0001F600x\nend");
	defer buf.free();

	// Line 1: 'あ' (1 UTF-16, 3 bytes), emoji (2 UTF-16, 4 bytes), 'x' (1 UTF-16, 1 byte)
	sz off = qbed::lsp_position_to_offset(&buf.text, { 1, 3 });
	test::eq(off, 7 + 7); // 7 bytes on line 0 + 3 + 4 bytes on line 1
	lsp::Position pos = qbed::offset_to_lsp_position(&buf.text, off);
	test::eq(pos.line, 1);
	test::eq(pos.character, 3);

	String k1 = qbed::canonical_file_key(mem, `/tmp/Foo\Bar.c3`);
	defer k1.free(mem);
	String k2 = qbed::canonical_file_key(mem, `/private/tmp/foo/bar.c3/`);
	defer k2.free(mem);
	$if env::DARWIN:
		test::eq(k1, k2);
	$endif
}

fn void workspace_lsp_shows_gutter_diagnostics_completion_hover_and_cross_file_definition() {
	@pool() {
		path::Path base = path::temp_directory(tmem)!!;
		path::Path root = base.tappend("qbed_step5_ws_lsp_test")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		(void)path::mkdir(root, recursive: true);
		defer (void)path::rmtree(root);

		path::Path src_dir = root.tappend("src")!!;
		(void)path::mkdir(src_dir, recursive: true);
		String proj = `{"langrev":"1","version":"0.1.0","sources":["src/**"],"targets":{"demo":{"type":"executable"}}}`;
		file::save(root.tappend("project.json")!!, proj)!!;

		path::Path helper_path = src_dir.tappend("helper.c3")!!;
		String helper_code = "module demo;\n\n<* Adds one to n. *>\nfn int add_one(int n) => n + 1;\n";
		file::save(helper_path, helper_code)!!;

		path::Path main_path = src_dir.tappend("main.c3")!!;
		String main_code = "module demo;\n\nfn int main() {\n\treturn add_one(41);\n}\n";
		file::save(main_path, main_code)!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_lsp_test::@open_lsp_ws(&app, path: main_path, text: main_code, root_dir: root);

		if (!qbed_lsp_test::wait_for_lsp_ready(&app, ws)) return; // skip cleanly if ccu-lsp is not on PATH

		// 1. Pointer hover via kit::on_hover_asked after kit::HOVER_DELAY on `add_one`.
		{
			Element* call_line = qbed_lsp_test::find_text_containing(app.root_tree(), "add_one(41)");
			test::@check(call_line != null, "could not find add_one call line in tree");
			kit::Editor* hover_ed = ws.get(&app)!!.active_editor().get(&app)!!;
			Style line_style = {
				.font = hover_ed.font,
				.font_size = hover_ed.font_size ?: app.theme.font_size.md,
				.line_height = hover_ed.look.own_box ? hover_ed.look.box.line_height : 0,
			};
			TextLayout layout = app.layout_text(call_line.text, float::inf, line_style);
			float hx = call_line.rect.x + layout.position_of(10).x; // inside `add_one`
			float hy = call_line.rect.y + call_line.rect.h / 2;

			app.set_time((Duration)1_000_000);
			app.pointer({ .kind = POINTER_MOVE, .x = hx, .y = hy });
			qbed_lsp_test::@step_lsp(&app);

			app.set_time((Duration)1_000_000 + kit::HOVER_DELAY + qbui::ms(10));
			bool got_hover = false;
			for (int i = 0; i < 120 && !got_hover; i++) {
				qbed_lsp_test::pump_tasks(&app);
				kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
				if (ed.hover_text.len > 0) got_hover = true;
				if (!got_hover) thread::sleep_ms(20);
			}
			test::@check(got_hover, "editor hover popup did not open after pointer dwell");
			kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
			test::@check(ed.hover_text.contains("add_one"));
			test::@check(qbed_lsp_test::find_text_containing(app.root_tree(), "Adds one to n.") != null);

			// Escape / editor action dismisses hover.
			qbed_lsp_test::press_key(&app, ESCAPE);
			test::eq(ws.get(&app)!!.active_editor().get(&app)!!.hover_text.len, 0);
		}

		// 2. Go to definition across files via F12 (jumps from main.c3 to helper.c3 line 3).
		{
			kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
			sz off = qbed::lsp_position_to_offset(&ed.buffer.text, { 3, 10 });
			ed.set_caret(off);
			(void)ws.get(&app)!!.active_editor().notify(&app);
			qbed_lsp_test::@step_lsp(&app);

			qbed_lsp_test::press_key(&app, F12);
			bool jumped = false;
			for (int i = 0; i < 120 && !jumped; i++) {
				qbed_lsp_test::pump_tasks(&app);
				if (ws.get(&app)!!.active_path().ends_with("helper.c3")) jumped = true;
				if (!jumped) thread::sleep_ms(20);
			}
			test::@check(jumped, "F12 go to definition did not jump to helper.c3");
			qbed::CaretPosition caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
			test::eq(caret.line, 4); // 1-based line 4 == 0-based line 3 (`fn int add_one`)
		}

		// Switch back to main.c3 (tab 0).
		{
			Cx cx = { .app = &app, .entity = ws.index };
			ws.get(&app)!!.select_tab(&cx, 0);
			qbed_lsp_test::@step_lsp(&app);
			test::@check(ws.get(&app)!!.active_path().ends_with("main.c3"));
		}

		// 3. Typing a word triggers app-supplied completion (complete_words + app_completes), and Enter accepts it.
		{
			kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
			ed.set_text("module demo;\n\nfn int main() {\n\treturn \n}\n");
			sz off = qbed::lsp_position_to_offset(&ed.buffer.text, { 3, 8 });
			ed.set_caret(off);
			(void)ws.get(&app)!!.active_editor().notify(&app);
			qbed_lsp_test::@step_lsp(&app);

			app.text({ .kind = TEXT, .text = "add_" });
			qbed_lsp_test::@step_lsp(&app);
			bool got_comp = false;
			for (int i = 0; i < 120 && !got_comp; i++) {
				qbed_lsp_test::pump_tasks(&app);
				if (ws.get(&app)!!.active_editor().get(&app)!!.completing) got_comp = true;
				if (!got_comp) thread::sleep_ms(20);
			}
			test::@check(got_comp, "editor completion popup did not open while typing a word");
			test::@check(qbed_lsp_test::find_text_containing(app.root_tree(), "add_one") != null);

			// Select `add_one` if not already row 0, then let Editor handle Enter to accept it.
			kit::Editor* comp_ed = ws.get(&app)!!.active_editor().get(&app)!!;
			foreach (i, &m : comp_ed.matches) {
				if (m.label == "add_one") {
					comp_ed.chosen = i;
					test::@check(!m.icon.is_empty(), "LSP completion item should carry a symbol-kind icon");
					break;
				}
			}
			qbed_lsp_test::press_key(&app, ENTER);
			test::@check(!ws.get(&app)!!.active_editor().get(&app)!!.completing);
			String updated = ws.get(&app)!!.active_editor().get(&app)!!.text(tmem);
			test::@check(updated.contains("return add_one"), "completion acceptance did not insert add_one");
		}

		// 4. Diagnostics in gutter + underlined text + F8 navigation after saving a c3c error.
		{
			kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
			ed.set_text("module demo;\n\nfn int main() {\n\tint x = \"bad\";\n\treturn x;\n}\n");
			(void)ws.get(&app)!!.active_editor().notify(&app);
			qbed_lsp_test::@step_lsp(&app);

			// Save triggers ccu-lsp c3c check.
			qbed_lsp_test::press_key(&app, (Key)'s', { .cmd = env::DARWIN, .ctrl = !env::DARWIN });
			bool got_diag = false;
			for (int i = 0; i < 200 && !got_diag; i++) {
				qbed_lsp_test::pump_tasks(&app);
				qbed::Tab* tab = ws.get(&app)!!.active_tab();
				if (tab && tab.syntax && tab.syntax.diagnostics.len() > 0) got_diag = true;
				if (!got_diag) thread::sleep_ms(25);
			}
			test::@check(got_diag, "expected c3c diagnostic in active tab after save");

			qbed::Tab* tab = ws.get(&app)!!.active_tab();
			test::eq(tab.syntax.diagnostics[0].severity, lsp::DiagnosticSeverity.ERROR);
			test::eq(tab.syntax.diagnostics[0].range.start.line, 3);
			Element* line_num = qbed_lsp_test::find_exact_text(app.root_tree(), "4");
			test::@check(line_num != null, "line number 4 not found in editor gutter");
			Element* gutter_icon = qbed_lsp_test::find_gutter_icon_on_row(app.root_tree(), line_num, ed.row_height);
			test::@check(gutter_icon != null, "diagnostic gutter icon not rendered left of line number 4");

			// Clicking the gutter marker focuses the diagnostic line and reports its message.
			float gx = gutter_icon.rect.x + gutter_icon.rect.w / 2;
			float gy = gutter_icon.rect.y + gutter_icon.rect.h / 2;
			app.pointer({ .kind = POINTER_DOWN, .x = gx, .y = gy, .button = qbui::LEFT_BUTTON, .clicks = 1 });
			app.pointer({ .kind = POINTER_UP, .x = gx, .y = gy, .button = qbui::LEFT_BUTTON });
			qbed_lsp_test::@step_lsp(&app);
			qbed::CaretPosition clicked_caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
			test::eq(clicked_caret.line, 4);
			test::@check(ws.get(&app)!!.status.len > 0);
			test::@check(ws.get(&app)!!.status_error);
			ws.get(&app)!!.set_status("");
			ed.set_caret(0);
			(void)ws.get(&app)!!.active_editor().notify(&app);
			qbed_lsp_test::@step_lsp(&app);

			Element* bad_line = qbed_lsp_test::find_underlined_line(
				app.root_tree(),
				`int x = "bad";`,
				qbed::DARK_THEME.danger
			);
			test::@check(bad_line != null, "diagnostic wavy underline run not rendered on error line");
			test::@check(qbui::is_sorted(bad_line.runs), "diagnostic overlay broke TextRun sort order");

			// F8 jumps to the diagnostic and displays its message in the status bar.
			qbed_lsp_test::press_key(&app, F8);
			qbed::CaretPosition caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
			test::eq(caret.line, 4);
			test::@check(ws.get(&app)!!.status.len > 0);
			test::@check(ws.get(&app)!!.status_error);

			// Fixing the error and saving clears the diagnostics.
			ed.set_text(main_code);
			(void)ws.get(&app)!!.active_editor().notify(&app);
			qbed_lsp_test::@step_lsp(&app);
			qbed_lsp_test::press_key(&app, (Key)'s', { .cmd = env::DARWIN, .ctrl = !env::DARWIN });
			bool cleared = false;
			for (int i = 0; i < 200 && !cleared; i++) {
				qbed_lsp_test::pump_tasks(&app);
				if (ws.get(&app)!!.active_tab().syntax.diagnostics.len() == 0) cleared = true;
				if (!cleared) thread::sleep_ms(25);
			}
			test::@check(cleared, "diagnostics did not clear after fixing and saving");
		}
	};
}
