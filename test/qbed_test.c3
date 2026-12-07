module qbed_test @test;
import qbed, qbui, qbui::entity;

fn void the_workspace_renders_without_a_window() {
	App app;
	app.init(mem);
	defer app.free();
	entity::create{qbed::Workspace}(&app, { });
	app.frame();
}
