module kit_command_palette_test;
import kit_candidates, qbui, qbui::kit, qbui::entity, std::os::env;

struct PaletteHost {
	entity::Handle{kit_candidates::CommandPalette} palette;
	sz confirmed_index;
	int confirms;
	int dismissals;
}

fn void PaletteHost.on_confirm(&self, Cx* cx) {
	self.confirmed_index = self.palette.get(cx)!!.chosen;
	self.confirms++;
}

fn void PaletteHost.on_dismiss(&self, Cx* cx) {
	self.dismissals++;
}

fn void PaletteHost.render(&self, Cx* cx) {
	kit::on_change(cx, self.palette, cx.on_click(&PaletteHost.on_confirm));
	kit_candidates::on_palette_dismiss(cx, self.palette, cx.on_click(&PaletteHost.on_dismiss));
	cx.@div({ .flex = COLUMN, .grow = 1 }) {
		cx.text("background");
		cx.view(self.palette);
	};
}

fn void palette_step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 900, 600, tmem, &app.fonts);
	};
}

fn void palette_press(App* app, Key key, Modifiers mods = { }) {
	app.key({ .kind = KEY_DOWN, .key = key, .mods = mods });
	app.key({ .kind = KEY_UP, .key = key, .mods = mods });
	palette_step(app);
}

fn void palette_type(App* app, String s) {
	app.text({ .kind = TEXT, .text = s });
	palette_step(app);
}

fn Element* find_palette_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_palette_text(c, target);
		if (found) return found;
	}
	return null;
}

module kit_command_palette_test @test;
import kit_candidates, qbui, qbui::kit, qbui::entity, std::os::env;

fn void format_chord_uses_platform_modifiers_and_uppercase_keys() {
	@pool() {
		String save = kit_candidates::format_chord("primary+s", tmem);
		String pal = kit_candidates::format_chord("primary+shift+p", tmem);
		String raw = kit_candidates::format_chord("Custom", tmem);
		if (env::DARWIN) {
			test::eq(save, "⌘S");
			test::eq(pal, "⇧⌘P");
		} else {
			test::eq(save, "Ctrl+S");
			test::eq(pal, "Ctrl+Shift+P");
		}
		test::eq(raw, "Custom");
	};
}

fn void command_palette_filters_navigates_skips_disabled_and_confirms() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	entity::Handle{kit_candidates::CommandPalette} pal = entity::create(&app, kit_candidates::command_palette(&app));
	entity::Handle{PaletteHost} host = entity::create(&app, (PaletteHost) { .palette = pal, .confirmed_index = -1 });
	app.set_root(host);
	palette_step(&app);

	kit_candidates::PaletteItem[] items = {
		{ .label = "File: New File", .shortcut = "primary+n" },
		{ .label = "File: Save", .shortcut = "primary+s", .disabled = true },
		{ .label = "File: Save As", .shortcut = "primary+shift+s" },
		{ .label = "View: Toggle Sidebar", .shortcut = "primary+b" },
	};
	Cx cx = { .app = &app, .entity = host.index };
	pal.@change(&cx ; kit_candidates::CommandPalette* p) {
		p.open_items(&cx, items, placeholder: "Run a command…");
	};
	palette_step(&app);

	test::@check(pal.get(&app)!!.open);
	test::eq(pal.get(&app)!!.filtered.len(), 4);
	test::eq(pal.get(&app)!!.highlighted, 0);

	// Down skips disabled item 1 ("File: Save") and lands on item 2 ("File: Save As")
	palette_press(&app, DOWN);
	test::eq(pal.get(&app)!!.highlighted, 2);

	// Up wraps/returns to item 0
	palette_press(&app, UP);
	test::eq(pal.get(&app)!!.highlighted, 0);

	// Typing filters live and picks the first enabled match ("File: Save As" since "File: Save" is disabled)
	palette_type(&app, "save");
	test::eq(pal.get(&app)!!.filtered.len(), 2);
	test::eq(pal.get(&app)!!.filtered[pal.get(&app)!!.highlighted].index, 2);

	// Enter confirms and closes the palette
	palette_press(&app, ENTER);
	test::@check(!pal.get(&app)!!.open);
	test::eq(host.get(&app)!!.confirms, 1);
	test::eq(host.get(&app)!!.confirmed_index, 2);
}

fn void command_palette_dismisses_on_escape_and_backdrop_click_and_confirms_on_row_click() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	entity::Handle{kit_candidates::CommandPalette} pal = entity::create(&app, kit_candidates::command_palette(&app));
	entity::Handle{PaletteHost} host = entity::create(&app, (PaletteHost) { .palette = pal, .confirmed_index = -1 });
	app.set_root(host);
	palette_step(&app);

	kit_candidates::PaletteItem[] items = {
		{ .label = "src/main.c3", .detail = "src" },
		{ .label = "src/workspace.c3", .detail = "src" },
	};
	Cx cx = { .app = &app, .entity = host.index };

	// Escape dismisses
	pal.@change(&cx ; kit_candidates::CommandPalette* p) {
		p.open_items(&cx, items);
	};
	palette_step(&app);
	palette_press(&app, ESCAPE);
	test::@check(!pal.get(&app)!!.open);
	test::eq(host.get(&app)!!.dismissals, 1);

	// Clicking the dimmed backdrop outside the centered 540px panel dismisses
	pal.@change(&cx ; kit_candidates::CommandPalette* p) {
		p.open_items(&cx, items);
	};
	palette_step(&app);
	app.pointer({ .kind = POINTER_DOWN, .x = 20, .y = 20, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = 20, .y = 20, .button = qbui::LEFT_BUTTON });
	palette_step(&app);
	test::@check(!pal.get(&app)!!.open);
	test::eq(host.get(&app)!!.dismissals, 2);

	// Clicking a row confirms that item
	pal.@change(&cx ; kit_candidates::CommandPalette* p) {
		p.open_items(&cx, items);
	};
	palette_step(&app);
	Element* row = find_palette_text(app.root_tree(), "src/workspace.c3");
	test::@check(row != null);
	float rx = row.rect.x + row.rect.w / 2;
	float ry = row.rect.y + row.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = rx, .y = ry, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = rx, .y = ry, .button = qbui::LEFT_BUTTON });
	palette_step(&app);
	test::@check(!pal.get(&app)!!.open);
	test::eq(host.get(&app)!!.confirms, 1);
	test::eq(host.get(&app)!!.confirmed_index, 1);
}

fn void command_palette_shows_empty_message_when_nothing_matches() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	entity::Handle{kit_candidates::CommandPalette} pal = entity::create(&app, kit_candidates::command_palette(&app));
	entity::Handle{PaletteHost} host = entity::create(&app, (PaletteHost) { .palette = pal, .confirmed_index = -1 });
	app.set_root(host);
	palette_step(&app);

	Cx cx = { .app = &app, .entity = host.index };
	pal.@change(&cx ; kit_candidates::CommandPalette* p) {
		p.open_items(&cx, { { .label = "File: Save" } }, empty_message: "No matching commands");
	};
	palette_step(&app);

	palette_type(&app, "zzzz");
	test::eq(pal.get(&app)!!.filtered.len(), 0);
	test::eq(pal.get(&app)!!.highlighted, -1);
	test::@check(find_palette_text(app.root_tree(), "No matching commands") != null);

	// Enter with no matches keeps the palette open without confirming
	palette_press(&app, ENTER);
	test::@check(pal.get(&app)!!.open);
	test::eq(host.get(&app)!!.confirms, 0);
}

fn void command_palette_scrolls_long_lists_to_keep_highlighted_row_visible() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	entity::Handle{kit_candidates::CommandPalette} pal = entity::create(&app, kit_candidates::command_palette(&app));
	entity::Handle{PaletteHost} host = entity::create(&app, (PaletteHost) { .palette = pal, .confirmed_index = -1 });
	app.set_root(host);
	palette_step(&app);

	@pool() {
		kit_candidates::PaletteItem[] many = mem::temp_array(kit_candidates::PaletteItem, 30);
		for (sz i = 0; i < 30; i++) {
			many[i] = { .label = string::tformat("Item %02d", i) };
		}
		Cx cx = { .app = &app, .entity = host.index };
		pal.@change(&cx ; kit_candidates::CommandPalette* p) {
			p.open_items(&cx, many);
		};
		palette_step(&app);

		test::eq(pal.get(&app)!!.highlighted, 0);
		test::@check(pal.get(&app)!!.scroll.y == 0);

		// PageDown moves down a page and scrolls the list to keep the highlighted row in view
		palette_press(&app, PAGE_DOWN);
		palette_press(&app, PAGE_DOWN);
		test::@check(pal.get(&app)!!.highlighted >= 15);
		test::@check(pal.get(&app)!!.scroll.y > 0);

		// Ctrl+P moves up one row; Enter confirms the highlighted item
		sz before = pal.get(&app)!!.highlighted;
		palette_press(&app, (Key)'p', { .ctrl = true });
		test::eq(pal.get(&app)!!.highlighted, before - 1);
		palette_press(&app, ENTER);
		test::eq(host.get(&app)!!.confirmed_index, before - 1);
	};
}
