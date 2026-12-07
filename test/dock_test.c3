module qbed_dock_test;
import kit_candidates::lsp, qbed, qbui, qbui::entity, qbui::kit, qbui::kit::headless, std::os::env, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] DOCK_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

macro void @step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 1000, 640, tmem, &app.fonts);
	};
}

macro WorkspaceHandle @open_dock_ws(
	App* app,
	String path = "",
	String text = "",
	String root_dir = "",
	String layout_json = ""
) {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : DOCK_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(
		app,
		path: path,
		text: text,
		root_dir: root_dir,
		enable_lsp: false,
		layout_json: layout_json
	);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.set_focus(ed.index, ed.generation);
	@step(app);
	(void)ws.get(app)!!.dock.notify(app); // as drawing the window does when a measured size changed
	@step(app);
	return ws;
}

macro void press_key(App* app, Key key, Modifiers mods = { }) {
	app.key({ .kind = KEY_DOWN, .key = key, .mods = mods });
	app.key({ .kind = KEY_UP, .key = key, .mods = mods });
	@step(app);
}

macro void press_primary(App* app, char ch, bool shift = false) {
	press_key(app, (Key)ch, { .cmd = env::DARWIN, .ctrl = !env::DARWIN, .shift = shift });
}

fn Element* find_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_text(c, target);
		if (found) return found;
	}
	return null;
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

module qbed_dock_test @test;
import kit_candidates::lsp, qbed, qbui, qbui::entity, qbui::kit, qbui::kit::headless, std::io::file, std::io::path;

fn void default_dock_layout_places_files_editor_and_bottom_panels() {
	kit::Dock d = qbed::make_dock();
	defer d.free();

	headless::DockNode root = d.nodes[d.root];
	test::@check(root.split && !root.vertical);
	test::eq_approx(root.share, qbed::DEFAULT_FILES_SHARE, places: 3);

	int files = d.find(qbed::PANEL_FILES);
	int editor = d.find(qbed::PANEL_EDITOR);
	int problems = d.find(qbed::PANEL_PROBLEMS);
	int output = d.find(qbed::PANEL_OUTPUT);

	test::eq(d.panels[files].group, root.first);
	headless::DockNode right = d.nodes[root.second];
	test::@check(right.split && right.vertical);
	test::eq_approx(right.share, qbed::DEFAULT_EDITOR_SHARE, places: 3);
	test::eq(d.panels[editor].group, right.first);
	test::eq(d.panels[problems].group, right.second);
	test::eq(d.panels[output].group, right.second);
	test::eq(d.nodes[right.second].shown, problems);
}

fn void dragging_a_dock_tab_rearranges_panels_and_persists_across_launches() {
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!.tappend("qbed_step6_layout_persist")!!;
		if (path::exists(dir)) (void)path::rmtree(dir);
		defer (void)path::rmtree(dir);
		path::Path layout_path = dir.tappend("layout.json")!!;

		// Launch 1: drag the "Files" dock tab onto the right side of the Editor group.
		String saved_json;
		{
			App app;
			defer app.free();
			WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: "demo.c3", text: "fn void main() {}\n");

			Element* files_tab = qbed_dock_test::find_text(app.root_tree(), "Files");
			Element* editor_tab = qbed_dock_test::find_text(app.root_tree(), "Editor");
			test::@check(files_tab != null && editor_tab != null);
			test::@check(files_tab.rect.x < editor_tab.rect.x, "Files starts left of Editor");

			float sx = files_tab.rect.x + files_tab.rect.w / 2;
			float sy = files_tab.rect.y + files_tab.rect.h / 2;
			// Right quarter of the Editor group (editor spans x ~= 221..1000, y ~= 32..480).
			float dx = 940;
			float dy = 220;

			app.pointer({ .kind = POINTER_DOWN, .x = sx, .y = sy, .button = qbui::LEFT_BUTTON });
			app.pointer({ .kind = POINTER_MOVE, .x = dx - 2, .y = dy });
			qbed_dock_test::@step(&app);
			app.pointer({ .kind = POINTER_MOVE, .x = dx, .y = dy });
			qbed_dock_test::@step(&app);
			app.pointer({ .kind = POINTER_UP, .x = dx, .y = dy, .button = qbui::LEFT_BUTTON });
			qbed_dock_test::@step(&app);
			(void)ws.get(&app)!!.dock.notify(&app);
			qbed_dock_test::@step(&app);

			Element* files_after = qbed_dock_test::find_text(app.root_tree(), "Files");
			Element* editor_after = qbed_dock_test::find_text(app.root_tree(), "Editor");
			test::@check(files_after != null && editor_after != null);
			test::@check(files_after.rect.x > editor_after.rect.x, "Files should now be docked right of Editor");

			kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
			saved_json = d.save(tmem);
			test::@check(qbed::save_dock_layout(d, layout_path));
			test::@check(file::exists(layout_path));
		}

		// Launch 2: restore the saved layout from disk and verify Files stays right of Editor.
		{
			String loaded_text = qbed::read_layout_file(tmem, layout_path);
			test::eq(loaded_text, saved_json);

			App app;
			defer app.free();
			WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(
				&app,
				path: "demo.c3",
				text: "fn void main() {}\n",
				layout_json: loaded_text
			);

			Element* files_restored = qbed_dock_test::find_text(app.root_tree(), "Files");
			Element* editor_restored = qbed_dock_test::find_text(app.root_tree(), "Editor");
			test::@check(files_restored != null && editor_restored != null);
			test::@check(files_restored.rect.x > editor_restored.rect.x, "Restored layout kept Files right of Editor");
			test::eq(ws.get(&app)!!.dock.get(&app)!!.save(tmem), saved_json);
		}
	};
}

fn void invalid_saved_layout_falls_back_to_default_layout() {
	kit::Dock d = qbed::make_dock(`{"not": "a layout"}`);
	defer d.free();

	kit::Dock expected = qbed::make_dock();
	defer expected.free();

	@pool() {
		test::eq(d.save(tmem), expected.save(tmem));
	};
}

fn void primary_j_toggles_bottom_panel_and_reset_layout_restores_default() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: "a.c3", text: "module a;\n");

	kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(qbed::dock_bottom_open(d));

	// Cmd/Ctrl+J parks Problems and Output behind Editor so Editor takes full height.
	qbed_dock_test::press_primary(&app, 'j');
	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(!qbed::dock_bottom_open(d));
	int ed = d.find(qbed::PANEL_EDITOR);
	test::eq(d.nodes[d.panels[ed].group].shown, ed);

	// Cmd/Ctrl+J again splits Problems and Output back below Editor.
	qbed_dock_test::press_primary(&app, 'j');
	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(qbed::dock_bottom_open(d));
	test::eq(d.panels[d.find(qbed::PANEL_PROBLEMS)].group, d.panels[d.find(qbed::PANEL_OUTPUT)].group);

	// Park both sidebar and bottom panel, then Reset Layout restores the default layout.
	qbed_dock_test::press_primary(&app, 'b');
	qbed_dock_test::press_primary(&app, 'j');
	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(!qbed::dock_panel_separate(d, qbed::PANEL_FILES));
	test::@check(!qbed::dock_bottom_open(d));

	qbed_dock_test::press_primary(&app, 'p', shift: true);
	app.text({ .kind = TEXT, .text = "reset layout" });
	qbed_dock_test::@step(&app);
	qbed_dock_test::press_key(&app, ENTER);

	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(qbed::dock_panel_separate(d, qbed::PANEL_FILES));
	test::@check(qbed::dock_bottom_open(d));
}

fn void problems_and_output_panels_display_entries_and_jump_on_click() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(
		&app,
		path: "broken.c3",
		text: "module broken;\n\nfn void f() {\n\tint x = \"bad\";\n}\n"
	);

	// Empty state shows "No problems." in the default Problems tab.
	test::@check(qbed_dock_test::find_text(app.root_tree(), "No problems.") != null);

	// Inject a diagnostic on line 4 (0-based line 3) and verify clicking it jumps the caret there.
	qbed::Tab* tab = ws.get(&app)!!.active_tab();
	tab.syntax.diagnostics.push(
		{
			.range = { .start = { 3, 9 }, .end = { 3, 14 } },
			.severity = ERROR,
			.message = "type mismatch".copy(mem),
		}
	);
	(void)ws.notify(&app);
	qbed_dock_test::@step(&app);

	Element* row = qbed_dock_test::find_text(app.root_tree(), "type mismatch");
	test::@check(row != null, "diagnostic message should render in Problems panel");
	float rx = row.rect.x + row.rect.w / 2;
	float ry = row.rect.y + row.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = rx, .y = ry, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = rx, .y = ry, .button = qbui::LEFT_BUTTON });
	qbed_dock_test::@step(&app);

	qbed::CaretPosition caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
	test::eq(caret.line, 4);
	test::eq(ws.get(&app)!!.status, "type mismatch");

	// Switching to the Output tab displays workspace log lines.
	ws.get(&app)!!.append_output("opened broken.c3");
	Element* output_tab = qbed_dock_test::find_text(app.root_tree(), "Output");
	test::@check(output_tab != null);
	float ox = output_tab.rect.x + output_tab.rect.w / 2;
	float oy = output_tab.rect.y + output_tab.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = ox, .y = oy, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = ox, .y = oy, .button = qbui::LEFT_BUTTON });
	qbed_dock_test::@step(&app);

	test::@check(qbed_dock_test::find_text_containing(app.root_tree(), "opened broken.c3") != null);
}

fn void dragging_a_panel_to_the_middle_merges_groups_and_open_file_reveals_editor() {
	@pool() {
		path::Path dir = path::temp_directory(tmem)!!.tappend("qbed_step6_merge_tabs")!!;
		if (path::exists(dir)) (void)path::rmtree(dir);
		path::mkdir(dir, recursive: true)!!;
		defer (void)path::rmtree(dir);
		path::Path sample = dir.tappend("sample.c3")!!;
		file::save(sample, "module sample;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, root_dir: dir);

		// Drag "Files" tab into the middle of the Editor group.
		Element* files_tab = qbed_dock_test::find_text(app.root_tree(), "Files");
		test::@check(files_tab != null);
		float sx = files_tab.rect.x + files_tab.rect.w / 2;
		float sy = files_tab.rect.y + files_tab.rect.h / 2;
		float mx = 610;
		float my = 240;

		app.pointer({ .kind = POINTER_DOWN, .x = sx, .y = sy, .button = qbui::LEFT_BUTTON });
		app.pointer({ .kind = POINTER_MOVE, .x = mx - 2, .y = my });
		qbed_dock_test::@step(&app);
		app.pointer({ .kind = POINTER_MOVE, .x = mx, .y = my });
		qbed_dock_test::@step(&app);
		app.pointer({ .kind = POINTER_UP, .x = mx, .y = my, .button = qbui::LEFT_BUTTON });
		qbed_dock_test::@step(&app);
		(void)ws.get(&app)!!.dock.notify(&app);
		qbed_dock_test::@step(&app);

		// Files and Editor now share a group with Files shown; clicking sample.c3 switches the group back to Editor.
		kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
		int files = d.find(qbed::PANEL_FILES);
		int editor = d.find(qbed::PANEL_EDITOR);
		test::eq(d.panels[files].group, d.panels[editor].group);
		test::eq(d.nodes[d.panels[files].group].shown, files);

		Element* file_row = qbed_dock_test::find_text(app.root_tree(), "sample.c3");
		test::@check(file_row != null);
		float fx = file_row.rect.x + file_row.rect.w / 2;
		float fy = file_row.rect.y + file_row.rect.h / 2;
		app.pointer({ .kind = POINTER_DOWN, .x = fx, .y = fy, .button = qbui::LEFT_BUTTON, .clicks = 1 });
		app.pointer({ .kind = POINTER_UP, .x = fx, .y = fy, .button = qbui::LEFT_BUTTON });
		qbed_dock_test::@step(&app);

		d = ws.get(&app)!!.dock.get(&app)!!;
		test::eq(d.nodes[d.panels[editor].group].shown, editor);
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), "sample.c3");
	};
}
