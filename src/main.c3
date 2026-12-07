// Entry point for qbed.
module qbed;
import qbui, qbui::entity;

fn int main() {
	App app;
	app.init(mem);
	defer app.free();
	app.follow_system_theme(LIGHT_THEME, DARK_THEME);

	entity::Handle{Workspace} ws = create_workspace(&app);
	if (catch app.open_window({ .title = "untitled — qbed", .width = 1200, .height = 800 }, ws)) return 1;
	app.run();
	return 0;
}
