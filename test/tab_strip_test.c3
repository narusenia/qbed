module kit_tab_strip_test;
import kit_candidates, qbui, qbui::entity, std::collections::list;

struct TabHost {
	List{kit_candidates::TabItem} items;
	sz active;
	Scroll scroll;
	sz last_closed;
	int adds;
}

fn void TabHost.free(&self) => self.items.free();

fn void TabHost.select(&self, Cx* cx, usz index) {
	if (index < (usz)self.items.len()) self.active = (sz)index;
}

fn void TabHost.close(&self, Cx* cx, usz index) {
	if (index >= (usz)self.items.len()) return;
	self.last_closed = (sz)index;
	self.items.remove_at((sz)index);
	if (!self.items.len()) {
		self.active = -1;
	} else if (self.active >= self.items.len()) {
		self.active = self.items.len() - 1;
	}
}

fn void TabHost.add(&self, Cx* cx) {
	self.adds++;
	ulong id = (ulong)self.items.len() + 100;
	self.items.push({ .id = id, .label = "new.txt" });
	self.active = self.items.len() - 1;
}

fn void TabHost.render(&self, Cx* cx) {
	cx.@div({ .flex = COLUMN, .grow = 1 }) {
		kit_candidates::@tab_strip(
			cx,
			self.items.array_view(),
			self.active,
			&self.scroll,
			&TabHost.select,
			&TabHost.close,
			on_add: cx.on_click(&TabHost.add)
		);
	};
}

fn void tab_step(App* app, float width = 500) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, width, 120, tmem, &app.fonts);
	};
}

fn Element* find_strip_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_strip_text(c, target);
		if (found) return found;
	}
	return null;
}

fn void click_strip_el(App* app, Element* el, uint button = qbui::LEFT_BUTTON) {
	float x = el.rect.x + el.rect.w / 2;
	float y = el.rect.y + el.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = x, .y = y, .button = button, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = x, .y = y, .button = button });
	tab_step(app);
}

module kit_tab_strip_test @test;
import kit_candidates, qbui, qbui::entity;

fn void tab_strip_selects_closes_middle_clicks_and_adds_tabs() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	TabHost init_host = { .active = 0, .last_closed = -1 };
	init_host.items.init(mem);
	init_host.items.push({ .id = 1, .label = "one.c3", .detail = "src", .modified = true });
	init_host.items.push({ .id = 2, .label = "two.c3" });
	init_host.items.push({ .id = 3, .label = "three.c3" });
	entity::Handle{TabHost} host = entity::create(&app, init_host);
	app.set_root(host);
	tab_step(&app);

	// detail label renders alongside tab title
	test::@check(find_strip_text(app.root_tree(), "src") != null);

	// clicking second tab selects it
	click_strip_el(&app, find_strip_text(app.root_tree(), "two.c3"));
	test::eq(host.get(&app)!!.active, 1);

	// clicking close button on third tab closes only that tab
	Element* three = find_strip_text(app.root_tree(), "three.c3");
	Element* close_btn = null;
	for (Element* c = three.parent.first_child; c; c = c.next) close_btn = c;
	click_strip_el(&app, close_btn);
	test::eq(host.get(&app)!!.items.len(), 2);
	test::eq(host.get(&app)!!.last_closed, 2);

	// middle-clicking first tab closes it
	click_strip_el(&app, find_strip_text(app.root_tree(), "one.c3"), qbui::MIDDLE_BUTTON);
	test::eq(host.get(&app)!!.items.len(), 1);
	test::eq(host.get(&app)!!.items[0].label, "two.c3");

	// clicking the trailing "+" button runs on_add
	Element* strip = app.root_tree().first_child;
	Element* add_container = null;
	for (Element* c = strip.first_child; c; c = c.next) add_container = c;
	click_strip_el(&app, add_container.first_child);
	test::eq(host.get(&app)!!.adds, 1);
	test::eq(host.get(&app)!!.items.len(), 2);
}

fn void tab_strip_scrolls_horizontally_when_tabs_overflow() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	TabHost init_host = { .active = 0 };
	init_host.items.init(mem);
	for (int i = 0; i < 12; i++) {
		init_host.items.push({ .id = (ulong)i + 1, .label = "document.c3" });
	}
	entity::Handle{TabHost} host = entity::create(&app, init_host);
	app.set_root(host);
	tab_step(&app, width: 320);

	test::@check(host.get(&app)!!.scroll.max_x > 0);
}
