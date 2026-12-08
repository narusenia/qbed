module qbed_dock_test;
import qbui::kit::lsp, qbed, qbui, qbui::entity, qbui::kit, qbui::kit::headless, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] DOCK_TEST_FONTS = { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" };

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
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

fn Element* find_doc_tab_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target && e.parent && e.parent.parent && e.parent.parent.on && e.parent.parent.on.middle_click) {
		return e;
	}
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_doc_tab_text(c, target);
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

fn Element* find_status_bar_icon_at_x(Element* e, float min_x, float max_x, float min_y) {
	if (!e) return null;
	if (e.icon && e.rect.y >= min_y && e.rect.x >= min_x && e.rect.x <= max_x) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_status_bar_icon_at_x(c, min_x, max_x, min_y);
		if (found) return found;
	}
	return null;
}

module qbed_dock_test @test;
import qbui::kit::lsp, qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, qbui::kit::headless, std::io::file, std::io::path;

fn void default_dock_layout_places_files_center_editor_and_hidden_bottom_panels() {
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
	test::eq(d.panels[files].stripe, headless::DockStripe.NONE);
	test::@check(!d.panels[files].sheet && !d.panels[files].icon.is_empty());
	test::@check(d.showing(files));

	headless::DockNode right = d.nodes[root.second];
	test::@check(right.split && right.vertical);
	test::eq_approx(right.share, qbed::DEFAULT_EDITOR_SHARE, places: 3);
	test::eq(d.panels[editor].group, right.first);
	test::@check(d.panels[editor].center);
	test::@check(d.showing(editor));

	test::eq(d.panels[problems].group, right.second);
	test::eq(d.panels[output].group, right.second);
	test::eq(d.panels[problems].stripe, headless::DockStripe.NONE);
	test::eq(d.panels[output].stripe, headless::DockStripe.NONE);
	test::@check(!d.panels[problems].sheet && !d.panels[output].sheet);
	test::@check(!d.showing(problems) && !d.showing(output), "bottom panels start hidden");

	// Center Editor renders no dock tab of its own, and Files starts at x == 0 (no side tool stripes).
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: "demo.c3", text: "module demo;\n");
	Element* files_tab = qbui::find_text(app.root_tree(), "Files");
	test::@check(files_tab != null && files_tab.rect.x < 40, "no left tool stripe");
	test::@check(qbui::find_text(app.root_tree(), "Editor") == null, "center editor must not show a dock tab");
	test::@check(qbui::find_text(app.root_tree(), "demo.c3") != null);
	test::@check(qbui::find_text(app.root_tree(), "Problems") == null, "hidden Problems renders no tab");
}

fn void dragging_a_dock_tab_rearranges_panels_and_persists_across_launches() {
	@pool() {
		path::Path dir = qbed_test_util::unique_temp_dir("qbed_step6b_layout_persist");
		if (path::exists(dir)) (void)path::rmtree(dir);
		defer (void)path::rmtree(dir);
		path::Path layout_path = dir.tappend("layout.json")!!;

		// Launch 1: drag the "Files" dock tab onto the right edge of the center Editor group.
		String saved_json;
		{
			App app;
			defer app.free();
			WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: "demo.c3", text: "fn void main() {}\n");

			Element* files_tab = qbui::find_text(app.root_tree(), "Files");
			Element* doc_tab = qbui::find_text(app.root_tree(), "demo.c3");
			test::@check(files_tab != null && doc_tab != null);
			test::@check(files_tab.rect.x < doc_tab.rect.x, "Files starts left of Editor");

			float sx = files_tab.rect.x + files_tab.rect.w / 2;
			float sy = files_tab.rect.y + files_tab.rect.h / 2;
			// Right quarter of the Editor pane (editor spans x ~= 221..1000).
			float dx = 940;
			float dy = 260;

			app.pointer({ .kind = POINTER_DOWN, .x = sx, .y = sy, .button = qbui::LEFT_BUTTON });
			app.pointer({ .kind = POINTER_MOVE, .x = dx - 2, .y = dy });
			app.step();
			app.pointer({ .kind = POINTER_MOVE, .x = dx, .y = dy });
			app.step();
			app.pointer({ .kind = POINTER_UP, .x = dx, .y = dy, .button = qbui::LEFT_BUTTON });
			app.step();
			ws.get(&app)!!.dock.notify(&app);
			app.step();

			Element* files_after = qbui::find_text(app.root_tree(), "Files");
			Element* doc_after = qbui::find_text(app.root_tree(), "demo.c3");
			test::@check(files_after != null && doc_after != null);
			test::@check(files_after.rect.x > doc_after.rect.x, "Files should now be docked right of Editor");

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

			Element* files_restored = qbui::find_text(app.root_tree(), "Files");
			Element* doc_restored = qbui::find_text(app.root_tree(), "demo.c3");
			test::@check(files_restored != null && doc_restored != null);
			test::@check(files_restored.rect.x > doc_restored.rect.x, "Restored layout kept Files right of Editor");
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

fn void hiding_panels_restores_their_split_and_status_bar_buttons_toggle_them() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: "a.c3", text: "module a;\n");

	kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
	int files = d.find(qbed::PANEL_FILES);
	int files_group = d.panels[files].group;
	int split = d.nodes[files_group].parent;
	ws.get(&app)!!.dock.@change(&app ; dock) {
		dock.nodes[split].share = 0.3f;
	};
	app.step();

	// Clicking the left status bar toggle hides Files without losing its group or split share.
	Element* left_toggle = qbed_dock_test::find_status_bar_icon_at_x(app.root_tree(), 0, 40, 610);
	test::@check(left_toggle != null, "left sidebar toggle icon missing in status bar");
	app.click_element(left_toggle);

	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_FILES));
	test::@check(qbui::find_text(app.root_tree(), "Files") == null);
	test::eq(d.panels[files].group, files_group);

	// Cmd/Ctrl+B brings Files right back at its previous split share.
	app.press("primary+b");
	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(qbed::dock_panel_showing(d, qbed::PANEL_FILES));
	test::eq_approx(d.nodes[split].share, 0.3f, places: 3);

	// Hide Files and open Output, then View: Reset Layout restores the default layout.
	app.press("primary+b");
	app.press("primary+shift+j");
	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_FILES));
	test::@check(qbed::dock_panel_showing(d, qbed::PANEL_OUTPUT));

	app.press("primary+shift+p");
	app.type_text("reset layout");
	app.press("enter");

	d = ws.get(&app)!!.dock.get(&app)!!;
	test::@check(qbed::dock_panel_showing(d, qbed::PANEL_FILES));
	test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_PROBLEMS));
	test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_OUTPUT));
	test::eq_approx(d.nodes[d.root].share, qbed::DEFAULT_FILES_SHARE, places: 3);
}

fn void bottom_problems_and_output_panels_open_persist_and_jump_on_click() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(
		&app,
		path: "broken.c3",
		text: "module broken;\n\nfn void f() {\n\tint x = \"bad\";\n}\n"
	);

	// Cmd/Ctrl+J reveals the bottom Problems panel showing "No problems.".
	app.press("primary+j");
	test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_PROBLEMS));
	test::@check(qbui::find_text(app.root_tree(), "No problems.") != null);

	// Inject a diagnostic on line 4 (0-based line 3) and verify clicking it jumps the caret there.
	qbed::Tab* tab = ws.get(&app)!!.active_tab();
	tab.syntax.diagnostics.push(
		{
			.range = { .start = { 3, 9 }, .end = { 3, 14 } },
			.severity = ERROR,
			.message = "type mismatch".copy(mem),
		}
	);
	ws.notify(&app);
	app.step();

	Element* row = qbui::find_text(app.root_tree(), "type mismatch");
	test::@check(row != null, "diagnostic message should render in Problems panel");
	app.click_element(row);

	qbed::CaretPosition caret = qbed::caret_position(ws.get(&app)!!.active_editor().get(&app)!!);
	test::eq(caret.line, 4);
	test::eq(ws.get(&app)!!.status, "type mismatch");

	// Cmd/Ctrl+Shift+J reveals Output in the same bottom group; both tabs show with Output active.
	ws.get(&app)!!.append_output("opened broken.c3");
	app.press("primary+shift+j");
	test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_OUTPUT));
	test::@check(qbui::find_text(app.root_tree(), "Problems") != null);
	test::@check(qbui::find_text(app.root_tree(), "Output") != null);
	test::@check(qbed_dock_test::find_text_containing(app.root_tree(), "opened broken.c3") != null);

	// Persisting the layout preserves which panels are hidden or visible.
	@pool() {
		String saved = ws.get(&app)!!.dock.get(&app)!!.save(tmem);
		kit::Dock restored = qbed::make_dock(saved);
		defer restored.free();
		test::@check(qbed::dock_panel_showing(&restored, qbed::PANEL_OUTPUT));
		test::@check(!restored.panels[restored.find(qbed::PANEL_PROBLEMS)].hidden);
	};
}

fn void center_editor_rejects_middle_drop_and_cannot_be_hidden() {
	App app;
	defer app.free();
	WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: "sample.c3", text: "module sample;\n");

	kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
	int files = d.find(qbed::PANEL_FILES);
	int editor = d.find(qbed::PANEL_EDITOR);
	int files_group = d.panels[files].group;

	// Dropping Files onto the middle of the center Editor group is refused.
	entity::Handle{kit::Dock} dock_h = ws.get(&app)!!.dock;
	dock_h.@update(&app ; cx, dock) {
		dock.drop(cx, { dock.panels[editor].group, MIDDLE }, { dock_h.index, files });
	};
	test::eq(d.panels[files].group, files_group);
	test::@check(d.panels[files].group != d.panels[editor].group);

	// Neither the center Editor panel nor an open document can be hidden.
	int doc = ws.get(&app)!!.tabs[0].dock_panel;
	d.set_hidden(editor, true);
	d.set_hidden(doc, true);
	test::@check(!d.panels[editor].hidden);
	test::@check(d.showing(doc));
}

fn void dragging_a_document_tab_splits_editors_and_closing_last_shows_empty_view() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step8_dock_docs");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path a = root.tappend("alpha.c3")!!;
		path::Path b = root.tappend("beta.c3")!!;
		file::save(a, "module alpha;\n")!!;
		file::save(b, "module beta;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: a, text: "module alpha;\n", root_dir: root);
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, b));
		};
		app.step();

		// Drag beta.c3 tab onto the right quarter of the editor group to split editors side-by-side.
		Element* beta_tab = qbed_dock_test::find_doc_tab_text(app.root_tree(), "beta.c3");
		test::@check(beta_tab != null, "beta.c3 document tab should render in dock");
		float sx = beta_tab.rect.x + beta_tab.rect.w / 2;
		float sy = beta_tab.rect.y + beta_tab.rect.h / 2;
		float dx = 940;
		float dy = 260;

		app.pointer({ .kind = POINTER_DOWN, .x = sx, .y = sy, .button = qbui::LEFT_BUTTON });
		app.pointer({ .kind = POINTER_MOVE, .x = dx - 2, .y = dy });
		app.step();
		app.pointer({ .kind = POINTER_MOVE, .x = dx, .y = dy });
		app.step();
		app.pointer({ .kind = POINTER_UP, .x = dx, .y = dy, .button = qbui::LEFT_BUTTON });
		app.step();
		ws.get(&app)!!.dock.notify(&app);
		app.step();

		// Both editors are now visible simultaneously in two separate dock groups.
		kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
		int pa = ws.get(&app)!!.tabs[0].dock_panel;
		int pb = ws.get(&app)!!.tabs[1].dock_panel;
		test::@check(d.panels[pa].group != d.panels[pb].group, "alpha.c3 and beta.c3 should be in distinct groups");
		Element* alpha_code = qbui::find_text(app.root_tree(), "module alpha;");
		Element* beta_code = qbui::find_text(app.root_tree(), "module beta;");
		test::@check(alpha_code != null && beta_code != null, "both split editors should be visible");
		test::@check(alpha_code.rect.x < beta_code.rect.x, "alpha.c3 stays left of beta.c3");

		// Clicking inside the left split editor activates alpha.c3.
		app.click(alpha_code.rect.x + 10, alpha_code.rect.y + alpha_code.rect.h / 2);
		test::eq(ws.get(&app)!!.active_path(), (String)a);

		// Saving and loading with both documents reopened preserves the split editor groups.
		String saved_split = d.save(tmem);
		kit::Dock restored = qbed::make_dock_base();
		defer restored.free();
		int ra = restored.open((String)a, "alpha.c3", kit::file_icon("alpha.c3"));
		int rb = restored.open((String)b, "beta.c3", kit::file_icon("beta.c3"));
		qbed::load_dock_layout(&restored, saved_split);
		test::@check(
			restored.panels[ra].group != restored.panels[rb].group,
			"saved layout should keep split document groups when files reopen before load"
		);

		// Closing both documents collapses the split and shows the center empty view.
		app.press("primary+w");
		test::eq(ws.get(&app)!!.tabs.len(), 1);
		test::eq(ws.get(&app)!!.active_path(), (String)b);

		app.press("primary+w");
		test::eq(ws.get(&app)!!.tabs.len(), 0);
		test::@check(qbui::find_text(app.root_tree(), "New File") != null, "empty editor view should show");
	};
}

fn void dock_on_change_syncs_active_tab_tree_and_focus_on_click_and_reset_keeps_active() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step10_dock_on_change");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path a = root.tappend("alpha.c3")!!;
		path::Path b = root.tappend("beta.c3")!!;
		file::save(a, "module alpha;\n")!!;
		file::save(b, "module beta;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(&app, path: a, text: "module alpha;\n", root_dir: root);
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, b));
		};
		app.step();
		test::eq(ws.get(&app)!!.active, 1);
		test::eq(ws.get(&app)!!.tree.get(&app)!!.active_path, (String)b);

		// Clicking the inactive alpha.c3 tab triggers dock.on_change -> Workspace.dock_active_changed.
		Element* alpha_tab = qbed_dock_test::find_doc_tab_text(app.root_tree(), "alpha.c3");
		test::@check(alpha_tab != null);
		app.click_element(alpha_tab);
		test::eq(ws.get(&app)!!.active, 0);
		test::eq(ws.get(&app)!!.tree.get(&app)!!.active_path, (String)a);
		test::@check(app.focused(ws.get(&app)!!.tabs[0].editor));

		// Clicking beta.c3 switches back, and Reset Layout keeps beta.c3 active in both Workspace and Dock.
		Element* beta_tab = qbed_dock_test::find_doc_tab_text(app.root_tree(), "beta.c3");
		test::@check(beta_tab != null);
		app.click_element(beta_tab);
		test::eq(ws.get(&app)!!.active, 1);
		test::eq(ws.get(&app)!!.tree.get(&app)!!.active_path, (String)b);

		ws.@update(&app ; cx, w) {
			w.reset_layout(cx);
		};
		app.step();
		test::eq(ws.get(&app)!!.active, 1);
		test::eq(ws.get(&app)!!.dock.get(&app)!!.active, ws.get(&app)!!.tabs[1].dock_panel);

		// Right-clicking a document tab triggers Dock.on_menu and opens the tab context menu.
		Element* tab_el = qbed_dock_test::find_doc_tab_text(app.root_tree(), "alpha.c3");
		test::@check(tab_el != null);
		app.click(tab_el.rect.x + tab_el.rect.w / 2, tab_el.rect.y + tab_el.rect.h / 2, qbui::RIGHT_BUTTON);
		test::@check(app.menus.context_open, "document tab right-click should open tab context menu");
		test::eq(ws.get(&app)!!.dock.get(&app)!!.menu_panel, ws.get(&app)!!.tabs[0].dock_panel);
	};
}

fn void toggle_sidebar_hides_whole_left_side_and_remembers_shown_panel() {
	// Case 1: Search is tabbed alongside Files in the left sidebar and is the active tab.
	{
		String tabbed_left = `{"split": "row", "share": 0.24,
			"first": {"tabs": ["files", "search"], "shown": "search"},
			"second": {"split": "column", "share": 0.76,
				"first": {"tabs": ["editor"], "shown": "editor"},
				"second": {"tabs": ["problems", "output"], "shown": "problems", "hidden": ["problems", "output"]}}}`;
		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(
			&app,
			path: "demo.c3",
			text: "module demo;\n",
			layout_json: tabbed_left
		);
		kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
		int files = d.find(qbed::PANEL_FILES);
		int search = d.find(qbed::PANEL_SEARCH);
		test::@check(qbed::dock_left_sidebar_showing(d));
		test::@check(qbed::dock_panel_showing(d, qbed::PANEL_SEARCH));
		test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_FILES));
		test::@check(!d.panels[files].hidden);

		// First Cmd/Ctrl+B hides the whole left side (both Search and Files), instead of switching to Files.
		app.press("primary+b");
		d = ws.get(&app)!!.dock.get(&app)!!;
		test::@check(!qbed::dock_left_sidebar_showing(d), "left sidebar should be completely hidden");
		test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_SEARCH));
		test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_FILES));
		test::@check(d.panels[files].hidden && d.panels[search].hidden);

		// Second Cmd/Ctrl+B restores the left side with Search still active and Files still unhidden beside it.
		app.press("primary+b");
		d = ws.get(&app)!!.dock.get(&app)!!;
		test::@check(qbed::dock_left_sidebar_showing(d), "left sidebar should reappear");
		test::@check(qbed::dock_panel_showing(d, qbed::PANEL_SEARCH), "Search should remain the shown tab");
		test::@check(!d.panels[files].hidden, "Files tab should remain available beside Search");
	}

	// Case 2: Left side is split vertically into Files (top) and Search (bottom), both showing.
	{
		String split_left = `{"split": "row", "share": 0.24,
			"first": {"split": "column", "share": 0.5,
				"first": {"tabs": ["files"], "shown": "files"},
				"second": {"tabs": ["search"], "shown": "search"}},
			"second": {"split": "column", "share": 0.76,
				"first": {"tabs": ["editor"], "shown": "editor"},
				"second": {"tabs": ["problems", "output"], "shown": "problems", "hidden": ["problems", "output"]}}}`;
		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_dock_test::@open_dock_ws(
			&app,
			path: "demo.c3",
			text: "module demo;\n",
			layout_json: split_left
		);
		kit::Dock* d = ws.get(&app)!!.dock.get(&app)!!;
		test::@check(qbed::dock_panel_showing(d, qbed::PANEL_FILES));
		test::@check(qbed::dock_panel_showing(d, qbed::PANEL_SEARCH));

		app.press("primary+b");
		d = ws.get(&app)!!.dock.get(&app)!!;
		test::@check(!qbed::dock_left_sidebar_showing(d), "all stacked left-side panels should hide");
		test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_FILES));
		test::@check(!qbed::dock_panel_showing(d, qbed::PANEL_SEARCH));

		app.press("primary+b");
		d = ws.get(&app)!!.dock.get(&app)!!;
		test::@check(qbed::dock_left_sidebar_showing(d));
		test::@check(qbed::dock_panel_showing(d, qbed::PANEL_FILES), "top-left Files should restore");
		test::@check(qbed::dock_panel_showing(d, qbed::PANEL_SEARCH), "bottom-left Search should restore");
	}
}
