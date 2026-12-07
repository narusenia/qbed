module kit_title_bar_test;
import kit_candidates, qbui, qbui::entity, std::os::env;

struct TitleHost {
	String workspace;
	String document;
	bool modified;
	bool mac_insets;
	bool window_controls;
	bool maximized;
	int minimizes;
	int maximizes;
	int closes;
}

fn void TitleHost.on_min(&self, Cx* cx) => self.minimizes++;

fn void TitleHost.on_max(&self, Cx* cx) {
	self.maximizes++;
	self.maximized = !self.maximized;
}

fn void TitleHost.on_close(&self, Cx* cx) => self.closes++;

fn void TitleHost.render(&self, Cx* cx) {
	cx.@div({ .flex = COLUMN, .grow = 1 }) {
		kit_candidates::title_bar(
			cx,
			{
				.workspace = self.workspace,
				.document = self.document,
				.modified = self.modified,
				.mac_insets = self.mac_insets,
				.window_controls = self.window_controls,
				.maximized = self.maximized,
				.on_minimize = cx.on_click(&TitleHost.on_min),
				.on_maximize = cx.on_click(&TitleHost.on_max),
				.on_close = cx.on_click(&TitleHost.on_close),
			}
		);
	};
}

fn void title_step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 600, 120, tmem, &app.fonts);
	};
}

fn Element* find_title_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_title_text(c, target);
		if (found) return found;
	}
	return null;
}

fn void click_at(App* app, float x, float y) {
	app.pointer({ .kind = POINTER_DOWN, .x = x, .y = y, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = x, .y = y, .button = qbui::LEFT_BUTTON });
	title_step(app);
}

module kit_title_bar_test @test;
import kit_candidates, qbui, qbui::entity, std::os::env;

fn void title_bar_icons_and_platform_defaults_match_specification() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (icon : kit_candidates::TitleBarIcon::values) {
		Icon parsed = app.icon(icon.svg)!!;
		test::@check(parsed.id > 0);
	}
	test::eq(kit_candidates::TITLE_BAR_HEIGHT, kit_candidates::TAB_STRIP_HEIGHT);
	if (env::DARWIN) {
		test::eq(kit_candidates::platform_titlebar(), Titlebar.TRANSPARENT);
		test::eq(kit_candidates::platform_traffic_lights().x, kit_candidates::MAC_TRAFFIC_LIGHTS.x);
		test::eq(kit_candidates::platform_traffic_lights().y, kit_candidates::MAC_TRAFFIC_LIGHTS.y);
	} else {
		test::eq(kit_candidates::platform_titlebar(), Titlebar.NONE);
	}
}

fn void mac_title_bar_reserves_traffic_light_space_and_drags() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	entity::Handle{TitleHost} host = entity::create(
		&app,
		(TitleHost) { .workspace = "project", .document = "src/main.c3", .modified = true, .mac_insets = true }
	);
	app.set_root(host);
	title_step(&app);

	Element* ws_label = find_title_text(app.root_tree(), "project");
	Element* doc_label = find_title_text(app.root_tree(), "src/main.c3");
	test::@check(ws_label != null && doc_label != null);
	test::@check(ws_label.rect.x >= kit_candidates::MAC_TRAFFIC_LIGHT_INSET);
	test::eq(app.window_area(300, 16), WindowArea.DRAG);
}

fn void frameless_title_bar_buttons_fire_actions_and_do_not_drag() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	entity::Handle{TitleHost} host = entity::create(
		&app,
		(TitleHost) { .workspace = "project", .document = "main.c3", .window_controls = true }
	);
	app.set_root(host);
	title_step(&app);

	// open center of the bar drags the window
	test::eq(app.window_area(260, 16), WindowArea.DRAG);

	// three 36px buttons sit at the right edge of the 600px bar: [492..528], [528..564], [564..600]
	float min_x = 600 - 2.5f * kit_candidates::WINDOW_CONTROL_WIDTH;
	float max_x = 600 - 1.5f * kit_candidates::WINDOW_CONTROL_WIDTH;
	float close_x = 600 - 0.5f * kit_candidates::WINDOW_CONTROL_WIDTH;

	test::eq(app.window_area(min_x, 16), WindowArea.NORMAL);
	test::eq(app.window_area(max_x, 16), WindowArea.NORMAL);
	test::eq(app.window_area(close_x, 16), WindowArea.NORMAL);

	click_at(&app, min_x, 16);
	click_at(&app, max_x, 16);
	click_at(&app, close_x, 16);

	test::eq(host.get(&app)!!.minimizes, 1);
	test::eq(host.get(&app)!!.maximizes, 1);
	test::@check(host.get(&app)!!.maximized);
	test::eq(host.get(&app)!!.closes, 1);
}
