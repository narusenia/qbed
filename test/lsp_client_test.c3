module lsp_client_test @test;
import kit_candidates::lsp, std::collections::list, std::io::file, std::io::path;

fn void uri_conversions_round_trip_posix_windows_and_spaces() {
	String u1 = lsp::path_to_uri(mem, "/Users/test/my project/main.c3");
	defer u1.free(mem);
	test::eq(u1, "file:///Users/test/my%20project/main.c3");

	String p1 = lsp::uri_to_path(mem, u1);
	defer p1.free(mem);
	test::eq(p1, "/Users/test/my project/main.c3");

	String u2 = lsp::path_to_uri(mem, `C:\work\my app\a.c3`);
	defer u2.free(mem);
	test::eq(u2, "file:///C:/work/my%20app/a.c3");

	String p2 = lsp::uri_to_path(mem, u2);
	defer p2.free(mem);
	test::eq(p2, "C:/work/my app/a.c3");
}

fn void utf16_and_utf8_column_conversions_handle_bmp_and_surrogate_pairs() {
	// 'a' (1 byte, 1 UTF-16), U+3042 'あ' (3 bytes, 1 UTF-16), U+1F600 emoji (4 bytes, 2 UTF-16), 'z' (1 byte, 1 UTF-16)
	String line = "a\u3042\U0001F600z";
	test::eq(lsp::utf16_col_to_byte(line, 0), 0);
	test::eq(lsp::utf16_col_to_byte(line, 1), 1);
	test::eq(lsp::utf16_col_to_byte(line, 2), 4);
	test::eq(lsp::utf16_col_to_byte(line, 4), 8);
	test::eq(lsp::utf16_col_to_byte(line, 5), 9);

	test::eq(lsp::byte_to_utf16_col(line, 0), 0);
	test::eq(lsp::byte_to_utf16_col(line, 1), 1);
	test::eq(lsp::byte_to_utf16_col(line, 4), 2);
	test::eq(lsp::byte_to_utf16_col(line, 8), 4);
	test::eq(lsp::byte_to_utf16_col(line, 9), 5);
}

fn void decode_lsp_messages_handles_diagnostics_completion_definition_and_hover() {
	String diag_json = `{"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file:///a.c3","diagnostics":[{"range":{"start":{"line":2,"character":4},"end":{"line":2,"character":9}},"severity":1,"source":"c3c","message":"bad type"}]}}`;
	lsp::LspEvent diag_ev = lsp::decode_lsp_message(mem, diag_json)!!;
	defer diag_ev.free(mem);
	test::eq(diag_ev.kind, lsp::LspEventKind.DIAGNOSTICS);
	test::eq(diag_ev.uri, "file:///a.c3");
	test::eq(diag_ev.diagnostics.len(), 1);
	test::eq(diag_ev.diagnostics[0].severity, lsp::DiagnosticSeverity.ERROR);
	test::eq(diag_ev.diagnostics[0].range.start.line, 2);
	test::eq(diag_ev.diagnostics[0].message, "bad type");

	String comp_json = `{"jsonrpc":"2.0","id":7,"result":{"isIncomplete":false,"items":[{"label":"alpha","kind":3,"detail":"fn void alpha()","insertText":"alpha"}]}}`;
	lsp::LspEvent comp_ev = lsp::decode_lsp_message(mem, comp_json, COMPLETION)!!;
	defer comp_ev.free(mem);
	test::eq(comp_ev.kind, lsp::LspEventKind.COMPLETION);
	test::eq(comp_ev.request_id, 7);
	test::eq(comp_ev.completions.len(), 1);
	test::eq(comp_ev.completions[0].label, "alpha");
	test::eq(comp_ev.completions[0].detail, "fn void alpha()");

	String def_json = `{"jsonrpc":"2.0","id":8,"result":[{"targetUri":"file:///b.c3","targetSelectionRange":{"start":{"line":10,"character":2},"end":{"line":10,"character":6}}}]}`;
	lsp::LspEvent def_ev = lsp::decode_lsp_message(mem, def_json, DEFINITION)!!;
	defer def_ev.free(mem);
	test::eq(def_ev.kind, lsp::LspEventKind.DEFINITION);
	test::eq(def_ev.locations.len(), 1);
	test::eq(def_ev.locations[0].uri, "file:///b.c3");
	test::eq(def_ev.locations[0].range.start.line, 10);

	String hover_json = `{"jsonrpc":"2.0","id":9,"result":{"contents":{"kind":"markdown","value":"fn int add(int a, int b)"}}}`;
	lsp::LspEvent hover_ev = lsp::decode_lsp_message(mem, hover_json, HOVER)!!;
	defer hover_ev.free(mem);
	test::eq(hover_ev.kind, lsp::LspEventKind.HOVER);
	test::eq(hover_ev.hover.contents, "fn int add(int a, int b)");
}

fn void live_ccu_lsp_reports_diagnostics_completion_hover_and_cross_file_definition() {
	@pool() {
		path::Path base = path::temp_directory(tmem)!!;
		path::Path root = base.tappend("qbed_lsp_client_live_test")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		(void)path::mkdir(root, recursive: true);
		defer (void)path::rmtree(root);

		path::Path src_dir = root.tappend("src")!!;
		(void)path::mkdir(src_dir, recursive: true);
		String proj_json = `{"langrev":"1","version":"0.1.0","sources":["src/**"],"targets":{"demo":{"type":"executable"}}}`;
		file::save(root.tappend("project.json")!!, proj_json)!!;

		path::Path helper_path = src_dir.tappend("helper.c3")!!;
		String helper_code = "module demo;\n\n<* Adds one to n. *>\nfn int add_one(int n) => n + 1;\n";
		file::save(helper_path, helper_code)!!;

		path::Path main_path = src_dir.tappend("main.c3")!!;
		String main_code = "module demo;\n\nfn int main() {\n\treturn add_one(41);\n}\n";
		file::save(main_path, main_code)!!;

		lsp::LspClient*? client = lsp::start({ "ccu-lsp" }, root, mem);
		if (catch client) return; // skip cleanly if ccu-lsp is not on PATH
		defer client.stop();

		List{lsp::LspEvent} events;
		events.init(mem);
		defer events.free();

		// Wait for initialize response by reading framed messages from stdout.
		for (int i = 0; i < 20 && !client.is_ready(); i++) {
			String raw = client.read_next_frame();
			test::@check(raw.len > 0, "unexpected EOF waiting for initialize");
			(void)client.process_frame(raw, &events);
			foreach (&ev : events) ev.free(mem);
			events.clear();
		}
		test::@check(client.is_ready(), "ccu-lsp failed to initialize");

		String main_uri = lsp::path_to_uri(mem, main_path);
		defer main_uri.free(mem);
		client.did_open(main_uri, "c3", 1, main_code)!!;

		// Line 3: "\treturn add_one(41);" -> character 10 is inside `add_one`
		long def_id = client.request_definition(main_uri, { 3, 10 })!!;
		long hover_id = client.request_hover(main_uri, { 3, 10 })!!;
		long comp_id = client.request_completion(main_uri, { 3, 12 })!!;

		bool got_def = false;
		bool got_hover = false;
		bool got_comp = false;
		for (int i = 0; i < 30 && (!got_def || !got_hover || !got_comp); i++) {
			String raw = client.read_next_frame();
			test::@check(raw.len > 0, "unexpected EOF waiting for responses");
			(void)client.process_frame(raw, &events);
			foreach (&ev : events) {
				if (ev.kind == DEFINITION && ev.request_id == def_id) {
					test::@check(ev.locations.len() >= 1, "expected definition location");
					test::@check(ev.locations[0].uri.ends_with("helper.c3"), "expected helper.c3");
					test::eq(ev.locations[0].range.start.line, 3);
					got_def = true;
				} else if (ev.kind == HOVER && ev.request_id == hover_id) {
					test::@check(ev.hover.contents.contains("add_one"), "expected add_one in hover");
					got_hover = true;
				} else if (ev.kind == COMPLETION && ev.request_id == comp_id) {
					bool found = false;
					foreach (&ci : ev.completions) {
						if (ci.label == "add_one") found = true;
					}
					test::@check(found, "expected add_one in completion items");
					got_comp = true;
				}
				ev.free(mem);
			}
			events.clear();
		}
		test::@check(got_def && got_hover && got_comp, "did not receive definition/hover/completion");

		// Introduce a type error, save to disk, notify didChange + didSave, and expect diagnostics.
		String bad_code = "module demo;\n\nfn int main() {\n\tint x = \"oops\";\n\treturn x;\n}\n";
		file::save(main_path, bad_code)!!;
		client.did_change(main_uri, 2, bad_code)!!;
		client.did_save(main_uri)!!;

		bool got_diag = false;
		for (int i = 0; i < 20 && !got_diag; i++) {
			String raw = client.read_next_frame();
			test::@check(raw.len > 0, "unexpected EOF waiting for diagnostics");
			(void)client.process_frame(raw, &events);
			foreach (&ev : events) {
				if (ev.kind == DIAGNOSTICS && ev.diagnostics.len() > 0) {
					test::eq(ev.diagnostics[0].severity, lsp::DiagnosticSeverity.ERROR);
					test::eq(ev.diagnostics[0].range.start.line, 3);
					got_diag = true;
				}
				ev.free(mem);
			}
			events.clear();
		}
		test::@check(got_diag, "expected c3c error diagnostic from ccu-lsp after save");
	};
}
