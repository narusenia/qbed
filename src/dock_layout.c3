// Dock panel definitions, default JSON layout, config-folder persistence and panel toggle helpers.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::kit::headless, std::io::file, std::io::path, std::os::env;

<* Panel id for the workspace file tree in the dock. *>
const String PANEL_FILES = "files";

<* Panel id for the code editor and open document tabs in the dock. *>
const String PANEL_EDITOR = "editor";

<* Panel id for the LSP diagnostics list in the dock. *>
const String PANEL_PROBLEMS = "problems";

<* Panel id for the workspace activity log in the dock. *>
const String PANEL_OUTPUT = "output";

<* Panels registered in a workspace's `kit::Dock`, as `{ id, title }` pairs. *>
// shortcut: qbui gap kit::Dock always renders a tab strip on every group (no chrome-less center panel), remove when qbui has it
const String[2][*] DOCK_PANELS = {
	{ PANEL_FILES, "Files" },
	{ PANEL_EDITOR, "Editor" },
	{ PANEL_PROBLEMS, "Problems" },
	{ PANEL_OUTPUT, "Output" },
};

<* Default share of the dock width given to the left Files panel. *>
const float DEFAULT_FILES_SHARE = 0.22f;

<* Default share of the right column height given to the Editor panel above the bottom panels. *>
const float DEFAULT_EDITOR_SHARE = 0.76f;

<* Default dock layout: Files on the left, Editor above Problems and Output. *>
const String DEFAULT_LAYOUT = `{"split": "row", "share": 0.22,
	"first": {"tabs": ["files"], "shown": "files"},
	"second": {"split": "column", "share": 0.76,
		"first": {"tabs": ["editor"], "shown": "editor"},
		"second": {"tabs": ["problems", "output"], "shown": "problems"}}}`;

<* Path to qbed's saved dock layout file inside the user's config folder, allocated in `allocator`. *>
fn String? layout_file_path(Allocator allocator) {
	@pool() {
		path::Path base = env::get_config_dir(tmem)!;
		path::Path full = base.tappend("qbed", "layout.json")!;
		return ((String)full).copy(allocator);
	};
}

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

<* Create a workspace `kit::Dock` with all panels registered, loaded from `saved_layout` or `DEFAULT_LAYOUT`. *>
fn kit::Dock make_dock(String saved_layout = "") {
	kit::Dock dock = kit::dock();
	foreach (panel : DOCK_PANELS) dock.add(panel[0], panel[1]);
	if (!saved_layout.len || @catch(dock.load(saved_layout)) != (fault) { }) {
		dock.load(DEFAULT_LAYOUT)!!;
	}
	return dock;
}

<* Whether the panel with `panel_id` is currently docked outside the Editor panel's group. *>
fn bool dock_panel_separate(kit::Dock* dock, String panel_id) {
	int panel = dock.find(panel_id);
	int editor = dock.find(PANEL_EDITOR);
	if (panel < 0 || editor < 0) return false;
	return dock.panels[panel].group != dock.panels[editor].group;
}

<* Whether either bottom panel (Problems or Output) is currently docked outside the Editor panel's group. *>
fn bool dock_bottom_open(kit::Dock* dock) {
	return dock_panel_separate(dock, PANEL_PROBLEMS) || dock_panel_separate(dock, PANEL_OUTPUT);
}

<* Make the panel with `panel_id` the active tab in its current dock group. *>
fn void dock_show_panel(kit::Dock* dock, String panel_id) {
	int panel = dock.find(panel_id);
	if (panel < 0) return;
	dock.nodes[dock.panels[panel].group].shown = panel;
}

<*
 Ensure the Files panel is visible: split it out to the left of the dock when tucked with Editor, or select its tab
 in its current group.
*>
fn void dock_reveal_files(kit::Dock* dock) {
	int files = dock.find(PANEL_FILES);
	if (files < 0) return;
	if (!dock_panel_separate(dock, PANEL_FILES)) {
		dock_split_files_left(dock, files);
		return;
	}
	dock.nodes[dock.panels[files].group].shown = files;
}

<*
 Toggle the Files sidebar panel: move it into the Editor group (keeping Editor shown) when docked separately, or split
 it back out to the left of the dock when tucked with Editor.
*>
fn void dock_toggle_files(kit::Dock* dock) {
	// shortcut: qbui gap kit::Dock panels cannot be hidden or collapsed, remove when qbui has it
	int files = dock.find(PANEL_FILES);
	int editor = dock.find(PANEL_EDITOR);
	if (files < 0 || editor < 0) return;
	if (dock.panels[files].group != dock.panels[editor].group) {
		int ed_group = dock.panels[editor].group;
		dock.move(files, ed_group, MIDDLE);
		dock.nodes[ed_group].shown = editor;
		return;
	}
	dock_split_files_left(dock, files);
}

<*
 Toggle the bottom Problems/Output panels: move them into the Editor group (keeping Editor shown) when docked
 separately, or split them back below the Editor group when tucked with Editor.
*>
fn void dock_toggle_bottom(kit::Dock* dock) {
	// shortcut: qbui gap kit::Dock panels cannot be hidden or collapsed, remove when qbui has it
	int problems = dock.find(PANEL_PROBLEMS);
	int output = dock.find(PANEL_OUTPUT);
	int editor = dock.find(PANEL_EDITOR);
	if (problems < 0 || output < 0 || editor < 0) return;
	int ed_group = dock.panels[editor].group;
	if (dock.panels[problems].group != ed_group || dock.panels[output].group != ed_group) {
		if (dock.panels[problems].group != ed_group) dock.move(problems, ed_group, MIDDLE);
		if (dock.panels[output].group != ed_group) dock.move(output, ed_group, MIDDLE);
		dock.nodes[ed_group].shown = editor;
		return;
	}
	dock.move(problems, ed_group, BOTTOM);
	int bottom_group = dock.panels[problems].group;
	int split = dock.nodes[bottom_group].parent;
	if (split >= 0 && dock.nodes[split].split) dock.nodes[split].share = DEFAULT_EDITOR_SHARE;
	dock.move(output, bottom_group, MIDDLE);
	dock.nodes[bottom_group].shown = problems;
}

fn void dock_split_files_left(kit::Dock* dock, int files) @private {
	dock.move(files, dock.root, LEFT);
	int group = dock.panels[files].group;
	int split = dock.nodes[group].parent;
	if (split >= 0 && dock.nodes[split].split) dock.nodes[split].share = DEFAULT_FILES_SHARE;
}
