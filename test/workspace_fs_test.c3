module qbed_fs_test;
import qbed, qbui, qbui::entity, qbui::kit, std::io::file, std::io::path, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] FS_TEST_FONTS = {
	"Menlo",
	"Helvetica",
	"DejaVu Sans Mono",
	"DejaVu Sans",
	"Consolas",
	"Segoe UI",
};

macro WorkspaceHandle @open_fs_ws(App* app, String path = "", String text = "", String root_dir = "") {
	app.init(mem);
	app.set_theme(qbed::DARK_THEME, (Duration)0);
	foreach (name : FS_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(app, path: path, text: text, root_dir: root_dir, enable_lsp: false);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = ws.get(app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.step(1000, 640);
	return ws;
}

module qbed_fs_test @test;
import qbed, qbed_test_util, qbui, qbui::entity, qbui::kit, std::io::file, std::io::path;

fn void external_disk_changes_reload_clean_tabs_and_flag_dirty_conflicts() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step9_ext_watch");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path doc = root.tappend("note.c3")!!;
		file::save(doc, "module one;\nint a = 1;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_fs_test::@open_fs_ws(&app, root_dir: (String)root);
		ws.@update(&app ; cx, w) {
			test::@check(w.open_file(cx, (String)doc));
		};
		app.step();

		// Move caret into the file, then modify the file externally while the buffer is clean.
		ws.get(&app)!!.active_editor().@change(&app ; kit::Editor* ed) {
			ed.select(7, 7);
		};
		app.step();

		file::save(doc, "module two;\nint b = 2;\n")!!;
		ws.@update(&app ; cx, w) {
			w.workspace_fs_changed(cx, { .kind = MODIFIED, .path = (String)doc });
		};
		app.step();

		kit::Editor* ed = ws.get(&app)!!.active_editor().get(&app)!!;
		test::eq(ed.text(tmem), "module two;\nint b = 2;\n");
		test::eq(ed.caret(), 7);
		test::@check(!ed.modified());
		test::@check(!ws.get(&app)!!.active_tab().disk_conflict);

		// Make unsaved edits in the buffer, then change the file on disk: keep unsaved edits and flag conflict.
		app.type_text("// edit ");
		test::@check(ed.modified());

		file::save(doc, "module three;\n")!!;
		ws.@update(&app ; cx, w) {
			w.workspace_fs_changed(cx, { .kind = MODIFIED, .path = (String)doc });
		};
		app.step();

		test::@check(ws.get(&app)!!.active_tab().disk_conflict);
		test::@check(ed.text(tmem).contains("// edit "));

		// Explicit Reload from Disk replaces the dirty buffer and clears the conflict flag.
		ws.@update(&app ; cx, w) {
			w.reload_active_file(cx);
		};
		app.step();
		test::eq(ed.text(tmem), "module three;\n");
		test::@check(!ed.modified());
		test::@check(!ws.get(&app)!!.active_tab().disk_conflict);

		// External deletion flags a conflict without closing the tab.
		file::delete((String)doc)!!;
		ws.@update(&app ; cx, w) {
			w.workspace_fs_changed(cx, { .kind = REMOVED, .path = (String)doc });
		};
		app.step();
		test::@check(ws.get(&app)!!.active_tab().disk_conflict);
		test::eq(ws.get(&app)!!.tabs.len(), 1);
	};
}

fn void file_tree_operations_create_rename_delete_and_preserve_expanded_folders() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_step9_tree_ops");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path existing = root.tappend("src/init.c3")!!;
		file::save(existing, "module init;\n")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_fs_test::@open_fs_ws(&app, root_dir: (String)root);

		// Expand the `src` folder in the tree.
		ws.get(&app)!!.tree.@change(&app ; kit::FileTree* ft) {
			test::@check(ft.rows.len() == 1 && ft.rows[0].name == "src");
			test::@check(ft.toggle(0));
		};
		app.step();
		test::@check(ws.get(&app)!!.tree.get(&app)!!.rows[0].expanded);

		// Create a new file inside `src` and verify `src` stays expanded and the new file opens.
		ws.@update(&app ; cx, w) {
			w.start_fs_prompt(cx, NEW_FILE);
			w.fs.input.@change(cx ; kit::TextField* tf) {
				tf.set_text("src/created.c3");
			};
			w.submit_fs_prompt(cx);
		};
		app.step();

		path::Path created = root.tappend("src/created.c3")!!;
		test::@check(file::exists((String)created));
		test::eq(ws.get(&app)!!.active_path(), (String)created);
		test::@check(ws.get(&app)!!.tree.get(&app)!!.rows[0].expanded, "expanded folder survives refresh");

		// Create a new folder `docs`.
		ws.@update(&app ; cx, w) {
			w.start_fs_prompt(cx, NEW_FOLDER);
			w.fs.input.@change(cx ; kit::TextField* tf) {
				tf.set_text("docs");
			};
			w.submit_fs_prompt(cx);
		};
		app.step();
		test::@check(file::is_dir((String)root.tappend("docs")!!));

		// Rename the active file `src/created.c3` -> `src/renamed.c3`.
		ws.@update(&app ; cx, w) {
			w.start_fs_prompt(cx, RENAME_FILE);
			w.fs.input.@change(cx ; kit::TextField* tf) {
				tf.set_text("src/renamed.c3");
			};
			w.submit_fs_prompt(cx);
		};
		app.step();
		path::Path renamed = root.tappend("src/renamed.c3")!!;
		test::@check(!file::exists((String)created));
		test::@check(file::exists((String)renamed));
		test::eq(ws.get(&app)!!.active_path(), (String)renamed);

		// Delete the active file and verify both disk file and tab are removed.
		ws.@update(&app ; cx, w) {
			w.start_fs_prompt(cx, CONFIRM_DELETE);
			w.confirm_delete_file(cx);
		};
		app.step();
		test::@check(!file::exists((String)renamed));
		test::eq(ws.get(&app)!!.tabs.len(), 0);
	};
}

fn void file_tree_ignores_build_dirs_shows_git_decor_and_opens_row_context_menu() {
	@pool() {
		path::Path root = qbed_test_util::unique_temp_dir("qbed_v082_tree_hooks");
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src")!!, recursive: true)!!;
		path::mkdir(root.tappend("build")!!, recursive: true)!!;
		path::mkdir(root.tappend("node_modules")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path main_c3 = root.tappend("src/main.c3")!!;
		file::save(main_c3, "module demo;\n")!!;
		file::save(root.tappend("build/out.bin")!!, "x")!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_fs_test::@open_fs_ws(&app, root_dir: (String)root);

		// ignore_of hides build/ and node_modules/, showing only src/.
		kit::FileTree* ft = ws.get(&app)!!.tree.get(&app)!!;
		test::eq(ft.rows.len(), 1);
		test::eq(ft.rows[0].name, "src");

		// Expand src/ and seed a MODIFIED Git status for src/main.c3 -> decor_of renders "M" badge.
		ws.get(&app)!!.tree.@change(&app ; kit::FileTree* t) {
			test::@check(t.toggle(0));
		};
		String key = qbed::canonical_file_key(tmem, (String)main_c3);
		ws.get(&app)!!.tasks.file_statuses.set(key, qbed::GitFileStatus.MODIFIED);
		ws.get(&app)!!.tree.notify(&app);
		app.step();

		Element* row = qbui::find_text(app.root_tree(), "main.c3");
		test::@check(row != null);
		test::@check(qbui::find_text(app.root_tree(), "M") != null, "Git status badge should render via decor_of");

		// Right-clicking main.c3 triggers FileTree.on_menu and opens the row context menu.
		app.click(row.rect.x + row.rect.w / 2, row.rect.y + row.rect.h / 2, qbui::RIGHT_BUTTON);
		test::@check(app.menus.context_open, "FileTree right-click should open row context menu");
		test::eq(ws.get(&app)!!.fs.menu_target, (String)main_c3);
	};
}
