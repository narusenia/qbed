// Entry point, command-line workspace/file loading and monospace font selection for qbed.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::entity, std::io, std::io::file, std::io::path;

<* Monospace fonts tried in order across macOS, Linux and Windows. *>
const String[*] MONOSPACE_FONTS = {
	"JetBrains Mono",
	"SF Mono",
	"Menlo",
	"Cascadia Mono",
	"DejaVu Sans Mono",
	"Liberation Mono",
	"Consolas",
};

<*
 Initial workspace folder or file loaded from command-line arguments; all non-empty strings are owned by the caller.
*>
struct StartupTarget {
	String root_dir; // non-empty when args[1] names a directory
	String path; // non-empty when args[1] names a file
	String text; // file contents when args[1] names a file
}

<* Free any heap strings owned by `target` in `allocator`. *>
fn void StartupTarget.free(&self, Allocator allocator) {
	if (self.root_dir.ptr) self.root_dir.free(allocator);
	if (self.path.ptr) self.path.free(allocator);
	if (self.text.ptr) self.text.free(allocator);
	*self = { };
}

<*
 Inspect `args[1]` into `allocator`: a directory opens as `root_dir`, a file loads into `path`/`text`, and no argument
 returns an empty StartupTarget. Fails with the underlying file fault when a file cannot be read.
*>
fn StartupTarget? load_startup_target(Allocator allocator, String[] args) {
	if (args.len <= 1) return { };
	String arg = args[1];
	if (file::is_dir(arg)) {
		String abs = resolve_path(allocator, arg);
		return { .root_dir = abs };
	}
	char[] data = file::load(allocator, arg)!;
	String abs = resolve_path(allocator, arg);
	return { .path = abs, .text = (String)data };
}

<* Load the first available monospace font from MONOSPACE_FONTS into `app`, or return 0 when none is installed. *>
fn FontId load_editor_font(App* app) {
	foreach (name : MONOSPACE_FONTS) {
		if (try id = app.add_system_font(name)) {
			logging::info("loaded monospace font %s", name);
			return id;
		}
	}
	logging::warn("no monospace system font found; falling back to default UI font");
	return 0;
}

fn String resolve_path(Allocator allocator, String raw) @private {
	if (try abs = raw.to_absolute_path(allocator)) return abs;
	return raw.copy(allocator);
}

fn int main(String[] args) {
	StartupTarget? target = load_startup_target(mem, args);
	if (catch err = target) {
		io::eprintfn("qbed: cannot open %s: %s", args[1], err);
		return 1;
	}
	defer target.free(mem);

	App app;
	app.init(mem);
	defer app.free();
	app.draw_context_menus();

	FontId mono = load_editor_font(&app);
	entity::Handle{Workspace} ws;
	@pool() {
		String cfg_dir = config_dir_path(tmem) ?? "";
		String saved_layout = read_layout_file(tmem);
		ws = create_workspace(
			&app,
			mono,
			path: target.path,
			text: target.text,
			root_dir: target.root_dir,
			layout_json: saved_layout,
			config_dir: cfg_dir,
			watch_settings: cfg_dir.len > 0,
			watch_workspace: target.root_dir.len > 0
		);
		Workspace* w = ws.get(&app)!!;
		app.follow_system_theme(w.settings.light_theme, w.settings.dark_theme);
		WindowOptions opts = {
			.title = window_title(target.path, tmem, target.root_dir),
			.width = 1200,
			.height = 800,
			.min_width = 480,
			.min_height = 320,
			.titlebar = kit::title_bar_frame(),
			.traffic_lights = kit::TRAFFIC_LIGHTS,
		};
		if (catch app.open_window(opts, ws)) return 1;
	};
	entity::Handle{kit::Editor} ed = ws.get(&app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.run();
	if (try w = ws.get(&app)) {
		if (try d = w.dock.get(&app)) (void)save_dock_layout(d);
	}
	return 0;
}
