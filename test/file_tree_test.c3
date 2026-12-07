module kit_file_tree_test;
import kit_candidates, qbui, qbui::kit, qbui::entity, std::io::file, std::io::path;

struct TreeHost {
	entity::Handle{kit_candidates::FileTree} tree;
	String opened;
	int opens;
}

fn void TreeHost.free(&self) {
	if (self.opened.ptr) self.opened.free(mem);
}

fn void TreeHost.on_tree_open(&self, Cx* cx) {
	String sel = self.tree.get(cx)!!.selected_path;
	if (self.opened.ptr) self.opened.free(mem);
	self.opened = sel.len ? sel.copy(mem) : (String) { };
	self.opens++;
}

fn void TreeHost.render(&self, Cx* cx) {
	kit::on_change(cx, self.tree, cx.on_click(&TreeHost.on_tree_open));
	cx.@div({ .flex = COLUMN, .grow = 1 }) {
		cx.view(self.tree);
	};
}

fn Element* find_tree_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_tree_text(c, target);
		if (found) return found;
	}
	return null;
}

fn void tree_step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 300, 400, tmem, &app.fonts);
	};
}

fn void click_tree_label(App* app, String label) {
	Element* found = find_tree_text(app.root_tree(), label);
	test::@check(found != null, "tree label %s not found", label);
	float x = found.rect.x + found.rect.w / 2;
	float y = found.rect.y + found.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = x, .y = y, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = x, .y = y, .button = qbui::LEFT_BUTTON });
	tree_step(app);
}

module kit_file_tree_test @test;
import kit_candidates, qbui, qbui::entity, std::io::file, std::io::path;

fn void file_tree_icons_parse_cleanly_in_qbui() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (icon : kit_candidates::FileTreeIcon::values) {
		Icon parsed = app.icon(icon.svg)!!;
		test::@check(parsed.id > 0);
	}
}

fn void file_tree_sorts_directories_before_files_and_skips_git() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_tree_sort")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::mkdir(root.tappend("z_dir")!!)!!;
		path::mkdir(root.tappend("A_dir")!!)!!;
		path::mkdir(root.tappend(".git")!!)!!;
		file::save(root.tappend("b.txt")!!, "b")!!;
		file::save(root.tappend("A.c3")!!, "a")!!;
		file::save(root.tappend(".DS_Store")!!, "junk")!!;

		kit_candidates::FileTree ft = kit_candidates::file_tree(root);
		defer ft.free();

		test::eq(ft.rows.len(), 4);
		test::eq(ft.rows[0].name, "A_dir");
		test::@check(ft.rows[0].is_dir);
		test::eq(ft.rows[1].name, "z_dir");
		test::@check(ft.rows[1].is_dir);
		test::eq(ft.rows[2].name, "A.c3");
		test::@check(!ft.rows[2].is_dir);
		test::eq(ft.rows[3].name, "b.txt");
		test::@check(!ft.rows[3].is_dir);
	};
}

fn void file_tree_expands_and_collapses_nested_folders() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_tree_fold")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("src", "nested")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		file::save(root.tappend("README.md")!!, "readme")!!;
		file::save(root.tappend("src", "main.c3")!!, "main")!!;
		file::save(root.tappend("src", "nested", "deep.c3")!!, "deep")!!;

		kit_candidates::FileTree ft = kit_candidates::file_tree(root);
		defer ft.free();

		test::eq(ft.rows.len(), 2);
		test::eq(ft.rows[0].name, "src");
		test::eq(ft.rows[1].name, "README.md");

		test::@check(ft.toggle(0));
		test::eq(ft.rows.len(), 4);
		test::@check(ft.rows[0].expanded);
		test::eq(ft.rows[1].name, "nested");
		test::eq(ft.rows[1].depth, 1);
		test::eq(ft.rows[2].name, "main.c3");
		test::eq(ft.rows[2].depth, 1);
		test::eq(ft.rows[3].name, "README.md");
		test::eq(ft.rows[3].depth, 0);

		test::@check(ft.toggle(1));
		test::eq(ft.rows.len(), 5);
		test::eq(ft.rows[2].name, "deep.c3");
		test::eq(ft.rows[2].depth, 2);

		test::@check(!ft.toggle(2));

		test::@check(ft.toggle(0));
		test::eq(ft.rows.len(), 2);
		test::@check(!ft.rows[0].expanded);
		test::eq(ft.rows[1].name, "README.md");
	};
}

fn void clicking_file_tree_rows_folds_folders_and_notifies_on_file_click() {
	@pool() {
		path::Path root = path::temp_directory(tmem)!!.tappend("qbed_step2_tree_click")!!;
		if (path::exists(root)) (void)path::rmtree(root);
		path::mkdir(root.tappend("lib")!!, recursive: true)!!;
		defer (void)path::rmtree(root);

		path::Path file_path = root.tappend("lib", "util.c3")!!;
		file::save(file_path, "module util;\n")!!;

		App app;
		app.init(mem);
		defer app.free();
		foreach (name : (String[]) {
			"Menlo",
			"Helvetica",
			"DejaVu Sans Mono",
			"DejaVu Sans",
			"Consolas",
			"Segoe UI"
		}) {
			if (@ok(app.load_system_font(name))) break;
		}
		entity::Handle{kit_candidates::FileTree} tree = entity::create(&app, kit_candidates::file_tree(root));
		entity::Handle{TreeHost} host = entity::create(&app, (TreeHost) { .tree = tree });
		app.set_root(host);
		tree_step(&app);

		click_tree_label(&app, "lib");
		test::eq(tree.get(&app)!!.rows.len(), 2);
		test::eq(host.get(&app)!!.opens, 0);

		click_tree_label(&app, "util.c3");
		test::eq(host.get(&app)!!.opens, 1);
		test::eq(host.get(&app)!!.opened, (String)file_path);
		test::eq(tree.get(&app)!!.active_path, (String)file_path);

		click_tree_label(&app, "lib");
		test::eq(tree.get(&app)!!.rows.len(), 1);
	};
}
