module kit_confirm_dialog_test;
import kit_candidates, qbui, qbui::entity;

struct ConfirmHost {
	bool open;
	int confirms;
	int cancels;
	int discards;
}

fn void ConfirmHost.confirm(&self, Cx* cx) {
	self.confirms++;
	self.open = false;
}

fn void ConfirmHost.cancel(&self, Cx* cx) {
	self.cancels++;
	self.open = false;
}

fn void ConfirmHost.discard(&self, Cx* cx) {
	self.discards++;
	self.open = false;
}

fn void ConfirmHost.render(&self, Cx* cx) {
	cx.@div({ .flex = COLUMN, .grow = 1 }) {
		if (self.open) {
			kit_candidates::confirm_dialog(
				cx,
				{
					.title = "Save changes?",
					.message = "Unsaved edits will be lost.",
					.confirm_label = "Save",
					.cancel_label = "Cancel",
					.discard_label = "Discard",
					.on_confirm = cx.on_click(&ConfirmHost.confirm),
					.on_cancel = cx.on_click(&ConfirmHost.cancel),
					.on_discard = cx.on_click(&ConfirmHost.discard),
				}
			);
		}
	};
}

fn void confirm_step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 600, 400, tmem, &app.fonts);
	};
}

fn Element* find_dialog_text(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_dialog_text(c, target);
		if (found) return found;
	}
	return null;
}

fn void click_dialog_label(App* app, String label) {
	Element* found = find_dialog_text(app.root_tree(), label);
	test::@check(found != null, "dialog label %s not found", label);
	float x = found.rect.x + found.rect.w / 2;
	float y = found.rect.y + found.rect.h / 2;
	app.pointer({ .kind = POINTER_DOWN, .x = x, .y = y, .button = qbui::LEFT_BUTTON, .clicks = 1 });
	app.pointer({ .kind = POINTER_UP, .x = x, .y = y, .button = qbui::LEFT_BUTTON });
	confirm_step(app);
}

module kit_confirm_dialog_test @test;
import kit_candidates, qbui, qbui::entity;

fn void confirm_dialog_handles_confirm_discard_cancel_and_escape() {
	App app;
	app.init(mem);
	defer app.free();
	foreach (name : (String[]) { "Menlo", "Helvetica", "DejaVu Sans Mono", "DejaVu Sans", "Consolas", "Segoe UI" }) {
		if (@ok(app.load_system_font(name))) break;
	}

	entity::Handle{ConfirmHost} host = entity::create(&app, (ConfirmHost) { .open = true });
	app.set_root(host);
	confirm_step(&app);

	test::@check(find_dialog_text(app.root_tree(), "Save changes?") != null);
	click_dialog_label(&app, "Save");
	test::eq(host.get(&app)!!.confirms, 1);
	test::@check(!host.get(&app)!!.open);

	host.get(&app)!!.open = true;
	(void)host.notify(&app);
	confirm_step(&app);
	click_dialog_label(&app, "Discard");
	test::eq(host.get(&app)!!.discards, 1);

	host.get(&app)!!.open = true;
	(void)host.notify(&app);
	confirm_step(&app);
	app.key({ .kind = KEY_DOWN, .key = ESCAPE });
	app.key({ .kind = KEY_UP, .key = ESCAPE });
	confirm_step(&app);
	test::eq(host.get(&app)!!.cancels, 1);
}
