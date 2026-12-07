module qbed;
import qbui;

struct Workspace {
	int unused;
}

fn void Workspace.render(&self, Cx* cx) {
	cx.text("qbed", { .font_size = cx.theme().font_size.md });
}

fn int main() {
	App app;
	app.init(mem);
	defer app.free();
	if (catch app.open_window({ .title = "qbed", .width = 1200, .height = 800 }, (Workspace) { })) return 1;
	app.run();
	return 0;
}
