// Dock panel definitions, default JSON layout, config-folder persistence and panel visibility helpers.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::kit::headless, std::collections::list, std::io::file, std::io::path;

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

<* Remembers which left-sidebar panels were open and active when `Cmd/Ctrl+B` hid the left side. *>
struct SidebarMemory {
	List{String} visible_ids; // heap-owned panel ids that were unhidden on the left side
	List{String} shown_ids; // heap-owned panel ids that were the shown tab of their left group
}

<* Initialize empty sidebar memory in `self`. *>
fn void SidebarMemory.init(&self) {
	*self = { };
	self.visible_ids.init(mem);
	self.shown_ids.init(mem);
}

<* Clear all remembered panel ids in `self`. *>
fn void SidebarMemory.clear(&self) {
	foreach (s : self.visible_ids) if (s.ptr) s.free(mem);
	self.visible_ids.clear();
	foreach (s : self.shown_ids) if (s.ptr) s.free(mem);
	self.shown_ids.clear();
}

<* Free all heap memory owned by `self`. *>
fn void SidebarMemory.free(&self) {
	self.clear();
	self.visible_ids.free();
	self.shown_ids.free();
	*self = { };
}

<* Whether any tool panel on the left side of `dock` is currently visible. *>
fn bool dock_left_sidebar_showing(kit::Dock* dock) {
	if (!dock) return false;
	@pool() {
		List{int} left;
		left.tinit();
		collect_left_sidebar_panels(dock, &left);
		foreach (panel : left) {
			headless::DockPanel* p = &dock.panels[panel];
			if (p.sheet ? dock.showing(panel) : !p.hidden) return true;
		}
		return false;
	};
}

<*
 Hide every visible panel on the left side of `dock` (recording which panels were visible and active in `memory`), or
 restore the previously shown left-side panels when the whole left side is hidden.
*>
fn void dock_toggle_left_sidebar(kit::Dock* dock, SidebarMemory* memory) {
	if (!dock) return;
	@pool() {
		List{int} left;
		left.tinit();
		collect_left_sidebar_panels(dock, &left);
		if (!left.len()) return;

		bool any_visible = false;
		foreach (panel : left) {
			headless::DockPanel* p = &dock.panels[panel];
			if (p.sheet ? dock.showing(panel) : !p.hidden) {
				any_visible = true;
				break;
			}
		}

		if (any_visible) {
			if (memory) {
				memory.clear();
				foreach (panel : left) {
					headless::DockPanel* p = &dock.panels[panel];
					bool vis = p.sheet ? dock.showing(panel) : !p.hidden;
					if (!vis) continue;
					memory.visible_ids.push(p.id.copy(mem));
					if (dock.showing(panel)) memory.shown_ids.push(p.id.copy(mem));
				}
			}
			foreach (panel : left) {
				headless::DockPanel* p = &dock.panels[panel];
				if (p.sheet ? dock.showing(panel) : !p.hidden) dock.set_hidden(panel, true);
			}
			return;
		}

		// Restore remembered visible panels still living on the left side, then re-select the remembered active tabs.
		bool restored = false;
		if (memory && memory.visible_ids.len()) {
			foreach (id : memory.visible_ids) {
				int panel = dock.find(id);
				if (panel >= 0 && list_has_int(&left, panel)) {
					dock.set_hidden(panel, false);
					restored = true;
				}
			}
			foreach (id : memory.shown_ids) {
				int panel = dock.find(id);
				if (panel >= 0 && list_has_int(&left, panel)) dock.set_hidden(panel, false);
			}
		}
		if (!restored) {
			// Fallback when the layout started hidden or saved panels moved elsewhere: restore each left group's shown
			// panel, else Files, else the first left panel.
			foreach (panel : left) {
				headless::DockPanel* p = &dock.panels[panel];
				if (!p.sheet && p.group >= 0 && dock.nodes[p.group].shown == panel) {
					dock.set_hidden(panel, false);
					restored = true;
				}
			}
		}
		if (!restored) {
			int files = dock.find(PANEL_FILES);
			if (files >= 0 && list_has_int(&left, files)) {
				dock.set_hidden(files, false);
			} else {
				dock.set_hidden(left[0], false);
			}
		}
	};
}

fn void collect_left_sidebar_panels(kit::Dock* dock, List{int}* out) @private {
	int center = dock.find(PANEL_EDITOR);
	if (center >= 0 && dock.panels[center].group >= 0) {
		int cur = dock.panels[center].group;
		while (cur >= 0) {
			int parent = dock.nodes[cur].parent;
			if (parent < 0) break;
			headless::DockNode* pnode = &dock.nodes[parent];
			if (pnode.split && !pnode.vertical && pnode.second == cur) {
				collect_subtree_tool_panels(dock, pnode.first, out);
			}
			cur = parent;
		}
	}
	foreach (i, &p : dock.panels) {
		if (p.sheet && p.stripe == LEFT && p.id.len && !list_has_int(out, (int)i)) out.push((int)i);
	}
	if (!out.len()) {
		int files = dock.find(PANEL_FILES);
		if (files >= 0) {
			int group = dock.panels[files].group;
			foreach (i, &p : dock.panels) {
				if (p.center || p.document || p.sheet || !p.id.len || p.group != group) continue;
				if (!list_has_int(out, (int)i)) out.push((int)i);
			}
		}
	}
}

fn void collect_subtree_tool_panels(kit::Dock* dock, int node_idx, List{int}* out) @private {
	if (node_idx < 0 || node_idx >= dock.nodes.len()) return;
	headless::DockNode* node = &dock.nodes[node_idx];
	if (!node.live) return;
	if (node.split) {
		collect_subtree_tool_panels(dock, node.first, out);
		collect_subtree_tool_panels(dock, node.second, out);
		return;
	}
	foreach (i, &p : dock.panels) {
		if (p.center || p.document || p.sheet || !p.id.len || p.group != node_idx) continue;
		if (!list_has_int(out, (int)i)) out.push((int)i);
	}
}

fn bool list_has_int(List{int}* list, int val) @private {
	foreach (x : *list) {
		if (x == val) return true;
	}
	return false;
}
