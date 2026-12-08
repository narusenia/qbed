module qbed_lsp_test;
import qbui::kit::lsp, qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, rope, std::io::file, std::io::path, std::thread, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] LSP_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };
const Duration LSP_WAIT_DEADLINE = 10_000 * time::MS;

macro WorkspaceHandle @open_lsp_ws(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : LSP_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: true);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

fn void pump_tasks(App* app) {
	app.step();
	if (app.needs_frame()) app.step();
}

fn bool deadline_exceeded(Clock start, Duration limit) => start.to_now().to_duration() >= limit;

fn bool wait_for_lsp_ready(App* app, WorkspaceHandle ws, Duration limit = LSP_WAIT_DEADLINE) {
	Clock start = clock::now();
	while (!deadline_exceeded(start, limit)) {
		pump_tasks(app);
		qbed::Workspace* w = ws.get(app)!!;
		if (w.lsp.client && w.lsp.client.is_ready()) return true;
		if (w.lsp.start_failed) return false;
		thread::sleep_ms(10);
	}
	return false;
}

fn bool has_c3c_error_on_line(qbed::Tab* tab, sz line) {
	if (!tab || !tab.syntax) return false;
	foreach (&d : tab.syntax.diagnostics) {
		// Ignore the stale parser diagnostic ("Expected ';'") left over from the completion edit in step 3;
		// wait for c3c's type-check diagnostic on `int x = "bad";` after save.
		if (d.severity == lsp::DiagnosticSeverity.ERROR && d.range.start.line == line && !d.message.contains(
			"Expected ';'"
		)) {
			return true;
		}
	}
	return false;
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

// Run the full LSP workspace scenario inside a helper so `defer app.free()` always stops ccu-lsp and joins
// every LspReadJob worker thread before the `@test` function asserts on the returned error string.
fn String run_workspace_lsp_scenario() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step5_ws_lsp_test");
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
		WorkspaceHandle ws = @open_lsp_ws(&app, path: (String)main_path, text: main_code, root_dir: (String)root);

		if (!wait_for_lsp_ready(&app, ws)) return ""; // skip cleanly if ccu-lsp is not on PATH

		// 1. Pointer hover via editor.on_hover_asked after kit::HOVER_DELAY on `add_one`.
		{
			Element* call_line = find_text_containing(app.root_tree(), "add_one(41)");
			if (!call_line) return "could not find add_one call line in tree".copy(mem);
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
			app.step();

			app.set_time((Duration)1_000_000 + kit::HOVER_DELAY + qbui::ms(10));
			bool got_hover = false;
			Clock start = clock::now();
			while (!got_hover && !deadline_exceeded(start, LSP_WAIT_DEADLINE)) {
				pump_tasks(&app);
				kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
				if (ed.hover_text.len > 0) {
					got_hover = true;
				} else {
					thread::sleep_ms(10);
				}
			}
			if (!got_hover) return "editor hover popup did not open after pointer dwell".copy(mem);
			kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
			if (!ed.hover_text.contains("add_one")) return "hover text did not mention add_one".copy(mem);
			if (!qbui::is_sorted(ed.hover_runs)) return "hover TextRuns were not sorted".copy(mem);
			if (!find_text_containing(app.root_tree(), "Adds one to n.")) {
				return "hover popup did not render doc comment".copy(mem);
			}

			// Escape / editor action dismisses hover.
			app.press("escape");
			if (ws.get(&app)!!.active_editor().get(&app)!!.hover_text.len != 0) {
				return "escape did not dismiss hover popup".copy(mem);
			}
		}

		// 2. Go to definition across files via F12 (jumps from main.c3 to helper.c3 line 3).
		{
			ws.get(&app)!!.active_editor().@change(&app ; ed) {
				ed.set_caret(qbed::lsp_position_to_offset(&ed.buffer.text, { 3, 10 }));
			};
			app.step();

			app.press("f12");
			bool jumped = false;
			Clock start = clock::now();
			while (!jumped && !deadline_exceeded(start, LSP_WAIT_DEADLINE)) {
				pump_tasks(&app);
				if (ws.get(&app)!!.active_path().ends_with("helper.c3")) {
					jumped = true;
				} else {
					thread::sleep_ms(10);
				}
			}
			if (!jumped) return "F12 go to definition did not jump to helper.c3".copy(mem);
			qbed::CaretPosition caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
			if (caret.line != 4) {
				return string::format(mem, "expected definition on line 4, got line %d", caret.line);
			}
		}

		// Switch back to main.c3 (tab 0).
		{
			ws.@update(&app ; cx, w) {
				w.select_tab(cx, 0);
			};
			app.step();
			if (!ws.get(&app)!!.active_path().ends_with("main.c3")) {
				return "failed to switch back to main.c3".copy(mem);
			}
		}

		// 3. Typing a word triggers app-supplied completion (complete_words + app_completes), and Enter accepts it.
		{
			ws.get(&app)!!.active_editor().@change(&app ; ed) {
				ed.set_text("module demo;\n\nfn int main() {\n\treturn \n}\n");
				ed.set_caret(qbed::lsp_position_to_offset(&ed.buffer.text, { 3, 8 }));
			};
			app.step();

			app.type_text("add_");
			bool got_comp = false;
			Clock start = clock::now();
			while (!got_comp && !deadline_exceeded(start, LSP_WAIT_DEADLINE)) {
				pump_tasks(&app);
				if (ws.get(&app)!!.active_editor().get(&app)!!.completing) {
					got_comp = true;
				} else {
					thread::sleep_ms(10);
				}
			}
			if (!got_comp) return "editor completion popup did not open while typing a word".copy(mem);
			if (!find_text_containing(app.root_tree(), "add_one")) {
				return "completion popup did not render add_one".copy(mem);
			}

			// Select `add_one` if not already row 0, then let Editor handle Enter to accept it.
			kit::Editor* comp_ed = ws.get(&app)!!.active_editor().get(&app)!!;
			foreach (i, &m : comp_ed.matches) {
				if (m.label == "add_one") {
					comp_ed.chosen = i;
					if (m.icon.is_empty()) {
						return "LSP completion item should carry a symbol-kind icon".copy(mem);
					}
					break;
				}
			}
			app.press("enter");
			if (ws.get(&app)!!.active_editor().get(&app)!!.completing) {
				return "completion popup stayed open after Enter".copy(mem);
			}
			String updated = ws.get(&app)!!.active_editor().get(&app)!!.text(tmem);
			if (!updated.contains("return add_one")) {
				return "completion acceptance did not insert add_one".copy(mem);
			}
		}

		// 4. Diagnostics in gutter + underlined text + F8 navigation after saving a c3c error.
		{
			ws.get(&app)!!.active_editor().@change(&app ; ed) {
				ed.set_text("module demo;\n\nfn int main() {\n\tint x = \"bad\";\n\treturn x;\n}\n");
			};
			app.step();

			// Save triggers ccu-lsp c3c check; wait for the compiler type-error diagnostic AND its rendered underline.
			app.press("primary+s");
			bool got_diag = false;
			Clock diag_start = clock::now();
			while (!got_diag && !deadline_exceeded(diag_start, LSP_WAIT_DEADLINE)) {
				pump_tasks(&app);
				qbed::Tab* tab = ws.get(&app)!!.active_tab();
				if (has_c3c_error_on_line(
					tab,
					3
				) && find_underlined_line(app.root_tree(), `int x = "bad";`, qbed::DARK_THEME.danger) != null) {
					got_diag = true;
				} else {
					thread::sleep_ms(15);
				}
			}
			if (!got_diag) return "expected c3c diagnostic and wavy underline in active tab after save".copy(mem);

			Element* line_num = qbui::find_text(app.root_tree(), "4");
			if (!line_num) return "line number 4 not found in editor gutter".copy(mem);
			Element* gutter_icon = find_gutter_icon_on_row(app.root_tree(), line_num, ws.get(&app)!!.active_editor()
				.get(&app)!!.row_height);
			if (!gutter_icon) return "diagnostic gutter icon not rendered left of line number 4".copy(mem);

			// Clicking the gutter marker focuses the diagnostic line and reports its message.
			app.click_element(gutter_icon);
			qbed::CaretPosition clicked_caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
			if (clicked_caret.line != 4) {
				return string::format(mem, "gutter click expected line 4, got %d", clicked_caret.line);
			}
			if (!ws.get(&app)!!.status.len || !ws.get(&app)!!.status_error) {
				return "gutter click did not show diagnostic error in status bar".copy(mem);
			}
			ws.get(&app)!!.set_status("");
			ws.get(&app)!!.active_editor().@change(&app ; ed) {
				ed.set_caret(0);
			};
			app.step();

			Element* bad_line = find_underlined_line(app.root_tree(), `int x = "bad";`, qbed::DARK_THEME.danger);
			if (!bad_line) return "diagnostic wavy underline run not rendered on error line".copy(mem);
			if (!qbui::is_sorted(bad_line.runs)) return "diagnostic overlay broke TextRun sort order".copy(mem);

			// F8 jumps to the diagnostic and displays its message in the status bar.
			app.press("f8");
			qbed::CaretPosition caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
			if (caret.line != 4) {
				return string::format(mem, "F8 expected line 4, got %d", caret.line);
			}
			if (!ws.get(&app)!!.status.len || !ws.get(&app)!!.status_error) {
				return "F8 did not display diagnostic error in status bar".copy(mem);
			}

			// Fixing the error and saving clears the diagnostics.
			ws.get(&app)!!.active_editor().@change(&app ; ed) {
				ed.set_text(main_code);
			};
			app.step();
			app.press("primary+s");
			bool cleared = false;
			Clock clear_start = clock::now();
			while (!cleared && !deadline_exceeded(clear_start, LSP_WAIT_DEADLINE)) {
				pump_tasks(&app);
				if (ws.get(&app)!!.active_tab().syntax.diagnostics.len() == 0) {
					cleared = true;
				} else {
					thread::sleep_ms(15);
				}
			}
			if (!cleared) return "diagnostics did not clear after fixing and saving".copy(mem);
		}
	};
	return "";
}

module qbed_lsp_test @test;
import qbui::kit::lsp, qbed, qbed::syntax, qbui, qbui::entity, qbui::kit, rope, std::collections::list, std::io::file, std::io::path, std::os::env, std::thread, std::time;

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
	String failure = qbed_lsp_test::run_workspace_lsp_scenario();
	defer if (failure.len) failure.free(mem);
	test::@check(failure.len == 0, "%s", failure);
}

fn void styled_hover_formatter_applies_monospace_font_and_syntax_colors_to_code_blocks() {
	qbed::syntax::SyntaxEngine engine;
	engine.init(mem);
	defer engine.free();
	Theme dark = qbed::DARK_THEME;
	qbed::syntax::SyntaxPalette pal = qbed::syntax_palette(&dark);

	String md = "```c3\nfn int add_one(int n)\n```\n\nAdds one to n.";
	@pool() {
		List{TextRun} runs;
		runs.tinit();
		String text = qbed::format_hover_styled(tmem, md, (FontId)7, &dark, &engine, &pal, &runs);
		test::@check(text.contains("fn int add_one(int n)"));
		test::@check(text.contains("Adds one to n."));
		test::@check(qbui::is_sorted(runs.array_view()));
		bool saw_code_font = false;
		bool saw_syntax_color = false;
		foreach (r : runs) {
			if (r.font == (FontId)7) saw_code_font = true;
			if (r.font == (FontId)7 && r.color == pal.keyword) saw_syntax_color = true;
		}
		test::@check(saw_code_font, "expected monospace FontId on fenced hover code block");
		test::@check(saw_syntax_color, "expected C3 syntax keyword color on fenced hover code block");
	};
}
