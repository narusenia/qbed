// Dock panel definitions, default JSON layout, config-folder persistence and panel visibility helpers.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::kit::headless, std::io::file, std::io::path;

<* Panel id for the workspace file tree in the dock. *>
const String PANEL_FILES = "files";

<* Panel id for the code editor and open document tabs in the dock. *>
const String PANEL_EDITOR = "editor";

<* Panel id for the LSP diagnostics list in the dock. *>
const String PANEL_PROBLEMS = "problems";

<* Panel id for the workspace activity log in the dock. *>
const String PANEL_OUTPUT = "output";

<* Panel id for the workspace-wide text search panel in the dock. *>
const String PANEL_SEARCH = "search";

<* Default share of the dock width given to the left Files panel. *>
const float DEFAULT_FILES_SHARE = 0.22f;

<* Default share of the right column height given to the Editor panel above the bottom panels. *>
const float DEFAULT_EDITOR_SHARE = 0.76f;

<* Default dock layout: Files on the left, center Editor above hidden Problems, Output and Search panels. *>
const String DEFAULT_LAYOUT = `{"split": "row", "share": 0.22,
	"first": {"tabs": ["files"], "shown": "files"},
	"second": {"split": "column", "share": 0.76,
		"first": {"tabs": ["editor"], "shown": "editor"},
		"second": {"tabs": ["problems", "output", "search"], "shown": "problems", "hidden": ["problems", "output", "search"]}}}`;

<* Path to qbed's saved dock layout file inside the user's config folder, allocated in `allocator`. *>
fn String? layout_file_path(Allocator allocator) => settings_file_path(allocator, "layout.json");

<*
 Read a saved dock layout file into `allocator`, returning an empty string when it does not exist or cannot be read.
*>
fn String read_layout_file(Allocator allocator, String file_path = "") {
	@pool() {
		String target = file_path;
		if (!target.len) {
			String? default_path = layout_file_path(tmem);
			if (catch default_path) return "";
			target = default_path;
		}
		char[]? data = file::load_temp(target);
		if (catch data) return "";
		return ((String)data).copy(allocator);
	};
}

<*
 Save `dock`'s layout JSON to `file_path` (or qbed's config folder when empty), creating parent directories if needed.
*>
fn bool save_dock_layout(kit::Dock* dock, String file_path = "") {
	@pool() {
		String target = file_path;
		if (!target.len) {
			String? default_path = layout_file_path(tmem);
			if (catch err = default_path) {
				logging::warn("cannot locate config directory for layout: %s", err);
				return false;
			}
			target = default_path;
		}
		String parent = directory_of(target);
		if (parent.len) {
			if (try dir = path::tnew(parent)) {
				if (catch err = path::mkdir(dir, recursive: true)) {
					logging::warn("cannot create layout folder %s: %s", parent, err);
					return false;
				}
			}
		}
		String json_text = dock.save(tmem);
		if (catch err = file::save(target, json_text)) {
			logging::warn("cannot save dock layout to %s: %s", target, err);
			return false;
		}
		logging::info("saved dock layout to %s", target);
		return true;
	};
}

<* Create a workspace `kit::Dock` with the center empty editor and tool panels registered, before loading a layout. *>
fn kit::Dock make_dock_base() {
	kit::Dock dock = kit::dock();
	dock.add_center(PANEL_EDITOR);
	dock.add(PANEL_FILES, "Files", qbui::icon(Lucide.FOLDER));
	dock.add(PANEL_PROBLEMS, "Problems", qbui::icon(Lucide.TRIANGLE_ALERT));
	dock.add(PANEL_OUTPUT, "Output", qbui::icon(Lucide.TERMINAL));
	dock.add(PANEL_SEARCH, "Search", qbui::icon(Lucide.SEARCH));
	return dock;
}

<* Load `saved_layout` into `dock`, falling back to `DEFAULT_LAYOUT` when empty or invalid. *>
fn void load_dock_layout(kit::Dock* dock, String saved_layout = "") {
	if (!saved_layout.len || @catch(dock.load(saved_layout)) != (fault) { }) {
		dock.load(DEFAULT_LAYOUT)!!;
	}
}

<* Create a workspace `kit::Dock` with all panels registered, loaded from `saved_layout` or `DEFAULT_LAYOUT`. *>
fn kit::Dock make_dock(String saved_layout = "") {
	kit::Dock dock = make_dock_base();
	load_dock_layout(&dock, saved_layout);
	return dock;
}

<* Whether the panel with `panel_id` is currently showing in `dock`. *>
fn bool dock_panel_showing(kit::Dock* dock, String panel_id) {
	int panel = dock.find(panel_id);
	return panel >= 0 && dock.showing(panel);
}

<* Show the panel with `panel_id` in `dock`, restoring it to its group. *>
fn void dock_show_panel(kit::Dock* dock, String panel_id) {
	int panel = dock.find(panel_id);
	if (panel >= 0) dock.set_hidden(panel, false);
}

<* Toggle visibility of the panel with `panel_id` in `dock`. *>
fn void dock_toggle_panel(kit::Dock* dock, String panel_id) {
	int panel = dock.find(panel_id);
	if (panel >= 0) dock.set_hidden(panel, dock.showing(panel));
}
