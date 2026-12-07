// Workspace command registry and recursive workspace file collector for the command palette and quick file search.
module qbed;
import qbed::logging, qbui, std::collections::list, std::io::path, std::sort;

<* Maximum number of workspace files collected by `collect_workspace_files`. *>
const sz MAX_WORKSPACE_FILES = 10_000;

<* Every user-invocable workspace command shared by the menu bar and the command palette. *>
enum CommandId {
	NEW_FILE,
	OPEN_FILE,
	OPEN_FOLDER,
	QUICK_OPEN_FILE,
	SAVE,
	SAVE_AS,
	CLOSE_TAB,
	CLOSE_WINDOW,
	UNDO,
	REDO,
	CUT,
	COPY,
	PASTE,
	SELECT_ALL,
	TRIGGER_COMPLETION,
	GO_TO_DEFINITION,
	SHOW_HOVER,
	NEXT_DIAGNOSTIC,
	COMMAND_PALETTE,
	TOGGLE_SIDEBAR,
	TOGGLE_PROBLEMS,
	TOGGLE_OUTPUT,
	RESET_LAYOUT,
	TOGGLE_WRAP,
	DARK_THEME,
	LIGHT_THEME,
	FOLLOW_SYSTEM_THEME,
}

<* Top-level menu group a workspace command belongs to. *>
enum CommandGroup {
	FILE,
	EDIT,
	VIEW,
}

<* Metadata for one workspace command, used to populate both menus and the command palette. *>
struct CommandSpec {
	CommandId id;
	CommandGroup group;
	String menu_label; // concise label shown in the menu bar
	String palette_label; // prefixed label shown in the command palette
	String keys; // qbui chord string, or empty when unbound
	bool needs_tab; // disabled when no editor tab is open
	bool is_edit; // operates on text editing (Undo/Redo/Cut/Copy/Paste/Select All)
	bool separator_before; // draws a menu separator line above this item
}

<* Canonical list of all workspace commands in menu order. *>
const CommandSpec[*] WORKSPACE_COMMANDS = {
	{ NEW_FILE, FILE, "New File", "File: New File", "primary+n", false, false, false },
	{ OPEN_FILE, FILE, "Open…", "File: Open…", "primary+o", false, false, false },
	{ OPEN_FOLDER, FILE, "Open Folder…", "File: Open Folder…", "primary+shift+o", false, false, false },
	{ QUICK_OPEN_FILE, FILE, "Quick Open File…", "File: Quick Open File…", "primary+p", false, false, false },
	{ SAVE, FILE, "Save", "File: Save", "primary+s", true, false, true },
	{ SAVE_AS, FILE, "Save As…", "File: Save As…", "primary+shift+s", true, false, false },
	{ CLOSE_TAB, FILE, "Close Tab", "File: Close Tab", "primary+w", false, false, true },
	{ CLOSE_WINDOW, FILE, "Close Window", "File: Close Window", "primary+shift+w", false, false, false },
	{ UNDO, EDIT, "Undo", "Edit: Undo", "primary+z", true, true, false },
	{ REDO, EDIT, "Redo", "Edit: Redo", "primary+shift+z", true, true, false },
	{ CUT, EDIT, "Cut", "Edit: Cut", "primary+x", true, true, true },
	{ COPY, EDIT, "Copy", "Edit: Copy", "primary+c", true, true, false },
	{ PASTE, EDIT, "Paste", "Edit: Paste", "primary+v", true, true, false },
	{ SELECT_ALL, EDIT, "Select All", "Edit: Select All", "primary+a", true, true, false },
	{ TRIGGER_COMPLETION, EDIT, "Trigger Completion", "Code: Trigger Completion", "ctrl+space", true, false, true },
	{ GO_TO_DEFINITION, EDIT, "Go to Definition", "Code: Go to Definition", "f12", true, false, false },
	{ SHOW_HOVER, EDIT, "Show Hover", "Code: Show Hover", "primary+k", true, false, false },
	{ NEXT_DIAGNOSTIC, EDIT, "Next Diagnostic", "Code: Next Diagnostic", "f8", true, false, false },
	{
		COMMAND_PALETTE,
		VIEW,
		"Command Palette…",
		"View: Command Palette…",
		"primary+shift+p",
		false,
		false,
		false
	},
	{ TOGGLE_SIDEBAR, VIEW, "Sidebar", "View: Toggle Sidebar", "primary+b", false, false, true },
	{ TOGGLE_PROBLEMS, VIEW, "Problems", "View: Toggle Problems", "primary+j", false, false, false },
	{ TOGGLE_OUTPUT, VIEW, "Output", "View: Toggle Output", "primary+shift+j", false, false, false },
	{ RESET_LAYOUT, VIEW, "Reset Layout", "View: Reset Layout", "", false, false, false },
	{ TOGGLE_WRAP, VIEW, "Wrap Lines", "View: Toggle Wrap Lines", "", false, false, true },
	{ DARK_THEME, VIEW, "Dark Theme", "View: Dark Theme", "", false, false, true },
	{ LIGHT_THEME, VIEW, "Light Theme", "View: Light Theme", "", false, false, false },
	{ FOLLOW_SYSTEM_THEME, VIEW, "Follow System Theme", "View: Follow System Theme", "", false, false, false },
};

<* Return the icon shown for workspace command `id` in menus and the command palette, or the zero Icon when none. *>
fn Icon command_icon(CommandId id) {
	switch (id) {
		case NEW_FILE: return qbui::icon(Lucide.FILE_PLUS);
		case OPEN_FILE: return qbui::icon(Lucide.FOLDER_OPEN);
		case OPEN_FOLDER: return qbui::icon(Lucide.FOLDER);
		case QUICK_OPEN_FILE: return qbui::icon(Lucide.SEARCH);
		case SAVE:
		case SAVE_AS: return qbui::icon(Lucide.SAVE);
		case CLOSE_TAB:
		case CLOSE_WINDOW: return qbui::icon(Lucide.X);
		case UNDO: return qbui::icon(Lucide.UNDO_2);
		case REDO: return qbui::icon(Lucide.REDO_2);
		case CUT: return qbui::icon(Lucide.SCISSORS);
		case COPY: return qbui::icon(Lucide.COPY);
		case PASTE: return qbui::icon(Lucide.CLIPBOARD);
		case TRIGGER_COMPLETION: return qbui::icon(Lucide.LIST);
		case GO_TO_DEFINITION: return qbui::icon(Lucide.EXTERNAL_LINK);
		case SHOW_HOVER: return qbui::icon(Lucide.INFO);
		case NEXT_DIAGNOSTIC: return qbui::icon(Lucide.TRIANGLE_ALERT);
		case COMMAND_PALETTE: return qbui::icon(Lucide.COMMAND);
		case TOGGLE_SIDEBAR: return qbui::icon(Lucide.PANEL_LEFT);
		case TOGGLE_PROBLEMS: return qbui::icon(Lucide.TRIANGLE_ALERT);
		case TOGGLE_OUTPUT: return qbui::icon(Lucide.TERMINAL);
		case RESET_LAYOUT: return qbui::icon(Lucide.REFRESH_CW);
		case DARK_THEME: return qbui::icon(Lucide.MOON);
		case LIGHT_THEME: return qbui::icon(Lucide.SUN);
		case FOLLOW_SYSTEM_THEME: return qbui::icon(Lucide.SETTINGS);
		default: return { };
	}
}

<* One file found under the workspace root directory; strings are heap-owned. *>
struct WorkspaceFile {
	String full_path; // absolute or normalized path on disk
	String rel_path; // forward-slash path relative to the workspace root
}

<* Free all heap strings inside `files` and clear the list. *>
fn void free_workspace_files(List{WorkspaceFile}* files) {
	foreach (&f : *files) {
		if (f.full_path.ptr) f.full_path.free(mem);
		if (f.rel_path.ptr) f.rel_path.free(mem);
	}
	files.clear();
}

<*
 Recursively collect files under `root_dir` into `out` (cleared first), skipping `.git`, `build`, `out`,
 `node_modules`, `.DS_Store` and symlinks, capped at `MAX_WORKSPACE_FILES` and sorted case-insensitively by `rel_path`.
*>
fn void collect_workspace_files(String root_dir, List{WorkspaceFile}* out) {
	free_workspace_files(out);
	if (!root_dir.len) return;
	@pool() {
		path::Path? root = path::tnew(root_dir);
		if (catch err = root) {
			logging::error("cannot walk workspace %s: %s", root_dir, err);
			return;
		}
		walk_workspace_dir(root, "", out);
	};
	if (out.len() > 1) quicksort(out.array_view(), &compare_workspace_files);
}

fn bool is_skipped_workspace_entry(String name) @private {
	return name == ".git" || name == "build" || name == "out" || name == "node_modules" || name == ".DS_Store";
}

fn void walk_workspace_dir(path::Path dir, String rel_prefix, List{WorkspaceFile}* out) @private {
	if (out.len() >= MAX_WORKSPACE_FILES) return;
	@pool() {
		path::PathList? entries = path::ls(tmem, dir, no_symlinks: true, relative: true);
		if (catch err = entries) {
			logging::warn("cannot list %s: %s", (String)dir, err);
			return;
		}
		foreach (entry : entries) {
			if (out.len() >= MAX_WORKSPACE_FILES) break;
			String name = entry;
			if (!name.len || is_skipped_workspace_entry(name)) continue;
			path::Path? full = dir.tappend(name);
			if (catch full) continue;
			String rel = rel_prefix.len ? string::tformat("%s/%s", rel_prefix, name) : name;
			if (path::is_dir(full)) {
				walk_workspace_dir(full, rel, out);
			} else {
				out.push({ .full_path = ((String)full).copy(mem), .rel_path = rel.copy(mem) });
			}
		}
	};
}

fn int compare_workspace_files(WorkspaceFile a, WorkspaceFile b) @private {
	int cmp = a.rel_path.compare_to_ignore_case(b.rel_path);
	return cmp != 0 ? cmp : a.rel_path.compare_to(b.rel_path);
}
