// Entry point, command-line file loading and monospace font selection for qbed.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::entity, std::io, std::io::file;

// c3fmt off
<* The command-line argument points to a directory rather than a file. *>
excuse IS_DIRECTORY;
// c3fmt on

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

<* File path and initial contents loaded from command-line arguments. *>
struct InitialFile {
	String path; // borrows from `args`, empty when no file was given
	String text; // owned in the caller's allocator, empty when no file was given
}

<*
 Read the file given in `args[1]` into `allocator`, or return an empty InitialFile when no path was passed.
 Fails with IS_DIRECTORY for directories, or the underlying file fault when reading fails.
*>
fn InitialFile? load_initial_file(Allocator allocator, String[] args) {
	if (args.len <= 1) return { };
	String path = args[1];
	if (file::is_dir(path)) return IS_DIRECTORY~;
	char[] data = file::load(allocator, path)!;
	return { .path = path, .text = (String)data };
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

fn int main(String[] args) {
	InitialFile? initial = load_initial_file(mem, args);
	if (catch err = initial) {
		io::eprintfn("qbed: cannot open %s: %s", args[1], err);
		return 1;
	}
	defer if (initial.text.ptr) initial.text.free(mem);

	App app;
	app.init(mem);
	defer app.free();
	app.follow_system_theme(LIGHT_THEME, DARK_THEME);
	app.draw_context_menus();

	FontId mono = load_editor_font(&app);
	entity::Handle{Workspace} ws = create_workspace(&app, mono, initial.path, initial.text);
	@pool() {
		WindowOptions opts = {
			.title = window_title(initial.path, tmem),
			.width = 1200,
			.height = 800,
			.min_width = 480,
			.min_height = 320,
		};
		if (catch app.open_window(opts, ws)) return 1;
	};
	entity::Handle{kit::Editor} ed = ws.get(&app)!!.editor;
	app.set_focus(ed.index, ed.generation);
	app.run();
	return 0;
}
