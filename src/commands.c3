// Workspace command registry and recursive workspace file collector for the command palette and quick file search.
module qbed;
import qbed::logging, qbui, std::collections::list, std::io::path, std::sort;

<* Maximum number of workspace files collected by `collect_workspace_files`. *>
const sz MAX_WORKSPACE_FILES = 10_000;

<* Every user-invocable workspace command shared by the menu bar and the command palette. *>
enum CommandId : (String key_name) {
	NEW_FILE { "new_file" },
	NEW_FILE_IN_FOLDER { "new_file_in_folder" },
	NEW_FOLDER { "new_folder" },
	RENAME_FILE { "rename_file" },
	DELETE_FILE { "delete_file" },
	REFRESH_FILES { "refresh_files" },
	RELOAD_FILE { "reload_file" },
	OPEN_FILE { "open_file" },
	OPEN_FOLDER { "open_folder" },
	OPEN_RECENT { "open_recent" },
	QUICK_OPEN_FILE { "quick_open_file" },
	SAVE { "save" },
	SAVE_AS { "save_as" },
	SAVE_ALL { "save_all" },
	CLOSE_TAB { "close_tab" },
	CLOSE_OTHER_TABS { "close_other_tabs" },
	CLOSE_ALL_TABS { "close_all_tabs" },
	COPY_RELATIVE_PATH { "copy_relative_path" },
	CLOSE_WINDOW { "close_window" },
	UNDO { "undo" },
	REDO { "redo" },
	CUT { "cut" },
	COPY { "copy" },
	PASTE { "paste" },
	SELECT_ALL { "select_all" },
	TOGGLE_COMMENT { "toggle_comment" },
	MOVE_LINE_UP { "move_line_up" },
	MOVE_LINE_DOWN { "move_line_down" },
	DUPLICATE_LINE { "duplicate_line" },
	INSERT_LINE_BELOW { "insert_line_below" },
	INSERT_LINE_ABOVE { "insert_line_above" },
	DELETE_LINE { "delete_line" },
	JOIN_LINES { "join_lines" },
	SORT_LINES_ASC { "sort_lines_asc" },
	SORT_LINES_DESC { "sort_lines_desc" },
	TRANSFORM_UPPERCASE { "transform_uppercase" },
	TRANSFORM_LOWERCASE { "transform_lowercase" },
	TOGGLE_LINE_ENDINGS { "toggle_line_endings" },
	SELECT_NEXT_OCCURRENCE { "select_next_occurrence" },
	INDENT_LINES { "indent_lines" },
	OUTDENT_LINES { "outdent_lines" },
	TRIM_TRAILING_WHITESPACE { "trim_trailing_whitespace" },
	FIND { "find" },
	REPLACE { "replace" },
	FIND_NEXT { "find_next" },
	FIND_PREV { "find_prev" },
	PROJECT_SEARCH { "project_search" },
	GO_TO_LINE { "go_to_line" },
	GO_TO_SYMBOL { "go_to_symbol" },
	GO_TO_WORKSPACE_SYMBOL { "go_to_workspace_symbol" },
	JUMP_TO_MATCHING_BRACKET { "jump_to_matching_bracket" },
	NAVIGATE_BACK { "navigate_back" },
	NAVIGATE_FORWARD { "navigate_forward" },
	TRIGGER_COMPLETION { "trigger_completion" },
	GO_TO_DEFINITION { "go_to_definition" },
	FIND_REFERENCES { "find_references" },
	RENAME_SYMBOL { "rename_symbol" },
	CODE_ACTIONS { "code_actions" },
	SIGNATURE_HELP { "signature_help" },
	SHOW_HOVER { "show_hover" },
	NEXT_DIAGNOSTIC { "next_diagnostic" },
	FORMAT_DOCUMENT { "format_document" },
	RUN_TESTS { "run_tests" },
	RUN_BUILD { "run_build" },
	RESTART_LSP { "restart_lsp" },
	COMMAND_PALETTE { "command_palette" },
	NEXT_TAB { "next_tab" },
	PREV_TAB { "prev_tab" },
	TOGGLE_SIDEBAR { "toggle_sidebar" },
	TOGGLE_SEARCH { "toggle_search" },
	TOGGLE_PROBLEMS { "toggle_problems" },
	TOGGLE_OUTPUT { "toggle_output" },
	CLEAR_OUTPUT { "clear_output" },
	RESET_LAYOUT { "reset_layout" },
	TOGGLE_WRAP { "toggle_wrap" },
	TOGGLE_WHITESPACE { "toggle_whitespace" },
	TOGGLE_INDENT_GUIDES { "toggle_indent_guides" },
	ZOOM_IN { "zoom_in" },
	ZOOM_OUT { "zoom_out" },
	ZOOM_RESET { "zoom_reset" },
	DARK_THEME { "dark_theme" },
	LIGHT_THEME { "light_theme" },
	FOLLOW_SYSTEM_THEME { "follow_system_theme" },
	OPEN_SETTINGS { "open_settings" },
	OPEN_SETTINGS_FILE { "open_settings_file" },
	OPEN_THEMES { "open_themes" },
	OPEN_KEYMAP { "open_keymap" },
	RELOAD_SETTINGS { "reload_settings" },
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
	String keys; // default qbui chord string, or empty when unbound
	bool needs_tab; // disabled when no editor tab is open
	bool is_edit; // operates on text editing (Undo/Redo/Cut/Copy/Paste/Select All)
	bool separator_before; // draws a menu separator line above this item
}

<* Canonical list of all workspace commands in menu order. *>
const CommandSpec[*] WORKSPACE_COMMANDS = {
	{ NEW_FILE, FILE, "New File", "File: New File", "primary+n", false, false, false },
	{ NEW_FILE_IN_FOLDER, FILE, "New File in Folder…", "File: New File in Folder…", "", false, false, false },
	{ NEW_FOLDER, FILE, "New Folder…", "File: New Folder…", "", false, false, false },
	{ RENAME_FILE, FILE, "Rename File…", "File: Rename Active File…", "", true, false, false },
	{ DELETE_FILE, FILE, "Delete File…", "File: Delete Active File…", "", true, false, false },
	{ REFRESH_FILES, FILE, "Refresh Files", "File: Refresh Files", "", false, false, false },
	{ RELOAD_FILE, FILE, "Reload from Disk", "File: Reload File from Disk", "", true, false, false },
	{ OPEN_FILE, FILE, "Open…", "File: Open…", "primary+o", false, false, false },
	{ OPEN_FOLDER, FILE, "Open Folder…", "File: Open Folder…", "primary+shift+o", false, false, false },
	{ OPEN_RECENT, FILE, "Open Recent…", "File: Open Recent…", "", false, false, false },
	{ QUICK_OPEN_FILE, FILE, "Quick Open File…", "File: Quick Open File…", "primary+p", false, false, false },
	{ SAVE, FILE, "Save", "File: Save", "primary+s", true, false, true },
	{ SAVE_AS, FILE, "Save As…", "File: Save As…", "primary+shift+s", true, false, false },
	{ SAVE_ALL, FILE, "Save All", "File: Save All", "primary+alt+s", false, false, false },
	{ CLOSE_TAB, FILE, "Close Tab", "File: Close Tab", "primary+w", false, false, true },
	{ CLOSE_OTHER_TABS, FILE, "Close Other Tabs", "File: Close Other Tabs", "", true, false, false },
	{ CLOSE_ALL_TABS, FILE, "Close All Tabs", "File: Close All Tabs", "", false, false, false },
	{ COPY_RELATIVE_PATH, FILE, "Copy Relative Path", "File: Copy Relative Path", "", true, false, false },
	{ CLOSE_WINDOW, FILE, "Close Window", "File: Close Window", "primary+shift+w", false, false, false },
	{ UNDO, EDIT, "Undo", "Edit: Undo", "primary+z", true, true, false },
	{ REDO, EDIT, "Redo", "Edit: Redo", "primary+shift+z", true, true, false },
	{ CUT, EDIT, "Cut", "Edit: Cut", "primary+x", true, true, true },
	{ COPY, EDIT, "Copy", "Edit: Copy", "primary+c", true, true, false },
	{ PASTE, EDIT, "Paste", "Edit: Paste", "primary+v", true, true, false },
	{ SELECT_ALL, EDIT, "Select All", "Edit: Select All", "primary+a", true, true, false },
	{ TOGGLE_COMMENT, EDIT, "Toggle Line Comment", "Edit: Toggle Line Comment", "primary+/", true, false, true },
	{ MOVE_LINE_UP, EDIT, "Move Line Up", "Edit: Move Line Up", "alt+up", true, false, false },
	{ MOVE_LINE_DOWN, EDIT, "Move Line Down", "Edit: Move Line Down", "alt+down", true, false, false },
	{ DUPLICATE_LINE, EDIT, "Duplicate Line", "Edit: Duplicate Line", "primary+shift+d", true, false, false },
	{ INSERT_LINE_BELOW, EDIT, "Insert Line Below", "Edit: Insert Line Below", "primary+enter", true, false, false },
	{
		INSERT_LINE_ABOVE,
		EDIT,
		"Insert Line Above",
		"Edit: Insert Line Above",
		"primary+shift+enter",
		true,
		false,
		false
	},
	{ DELETE_LINE, EDIT, "Delete Line", "Edit: Delete Line", "primary+shift+k", true, false, false },
	{ JOIN_LINES, EDIT, "Join Lines", "Edit: Join Lines", "alt+j", true, false, false },
	{ SORT_LINES_ASC, EDIT, "Sort Lines Ascending", "Edit: Sort Lines Ascending", "", true, false, false },
	{ SORT_LINES_DESC, EDIT, "Sort Lines Descending", "Edit: Sort Lines Descending", "", true, false, false },
	{ TRANSFORM_UPPERCASE, EDIT, "Transform to Uppercase", "Edit: Transform to Uppercase", "", true, false, false },
	{ TRANSFORM_LOWERCASE, EDIT, "Transform to Lowercase", "Edit: Transform to Lowercase", "", true, false, false },
	{
		TOGGLE_LINE_ENDINGS,
		EDIT,
		"Toggle Line Endings (LF/CRLF)",
		"Edit: Toggle Line Endings (LF/CRLF)",
		"",
		true,
		false,
		false
	},
	{
		SELECT_NEXT_OCCURRENCE,
		EDIT,
		"Select Next Occurrence",
		"Edit: Select Next Occurrence",
		"primary+d",
		true,
		false,
		false
	},
	{ INDENT_LINES, EDIT, "Indent Lines", "Edit: Indent Lines", "primary+]", true, false, false },
	{ OUTDENT_LINES, EDIT, "Outdent Lines", "Edit: Outdent Lines", "primary+[", true, false, false },
	{
		TRIM_TRAILING_WHITESPACE,
		EDIT,
		"Trim Trailing Whitespace",
		"Edit: Trim Trailing Whitespace",
		"",
		true,
		false,
		false
	},
	{ FIND, EDIT, "Find…", "Edit: Find…", "primary+f", true, false, true },
	{ REPLACE, EDIT, "Replace…", "Edit: Find & Replace…", "primary+alt+f", true, false, false },
	{ FIND_NEXT, EDIT, "Find Next", "Edit: Find Next", "f3", true, false, false },
	{ FIND_PREV, EDIT, "Find Previous", "Edit: Find Previous", "shift+f3", true, false, false },
	{ PROJECT_SEARCH, EDIT, "Find in Files…", "Edit: Find in Files…", "primary+shift+f", false, false, false },
	{ GO_TO_LINE, EDIT, "Go to Line…", "Edit: Go to Line…", "ctrl+g", true, false, false },
	{ GO_TO_SYMBOL, EDIT, "Go to Symbol…", "Code: Go to Symbol in File…", "primary+r", true, false, false },
	{
		GO_TO_WORKSPACE_SYMBOL,
		EDIT,
		"Go to Symbol in Workspace…",
		"Code: Go to Symbol in Workspace…",
		"primary+t",
		false,
		false,
		false
	},
	{
		JUMP_TO_MATCHING_BRACKET,
		EDIT,
		"Jump to Matching Bracket",
		"Navigate: Jump to Matching Bracket",
		"ctrl+m",
		true,
		false,
		false
	},
	{ NAVIGATE_BACK, EDIT, "Navigate Back", "Navigate: Back", "alt+[", false, false, false },
	{ NAVIGATE_FORWARD, EDIT, "Navigate Forward", "Navigate: Forward", "alt+]", false, false, false },
	{ TRIGGER_COMPLETION, EDIT, "Trigger Completion", "Code: Trigger Completion", "ctrl+space", true, false, true },
	{ GO_TO_DEFINITION, EDIT, "Go to Definition", "Code: Go to Definition", "f12", true, false, false },
	{ FIND_REFERENCES, EDIT, "Find References", "Code: Find References", "shift+f12", true, false, false },
	{ RENAME_SYMBOL, EDIT, "Rename Symbol…", "Code: Rename Symbol…", "f2", true, false, false },
	{
		CODE_ACTIONS,
		EDIT,
		"Quick Fix / Code Actions…",
		"Code: Quick Fix / Code Actions…",
		"primary+.",
		true,
		false,
		false
	},
	{
		SIGNATURE_HELP,
		EDIT,
		"Show Signature Help",
		"Code: Show Signature Help",
		"primary+shift+space",
		true,
		false,
		false
	},
	{ SHOW_HOVER, EDIT, "Show Hover", "Code: Show Hover", "primary+k", true, false, false },
	{ NEXT_DIAGNOSTIC, EDIT, "Next Diagnostic", "Code: Next Diagnostic", "f8", true, false, false },
	{ FORMAT_DOCUMENT, EDIT, "Format Document", "Code: Format Document", "alt+shift+f", true, false, false },
	{ RUN_TESTS, EDIT, "Run Tests", "Tasks: Run Tests (c3ro test)", "", false, false, true },
	{ RUN_BUILD, EDIT, "Build Project", "Tasks: Build Project (c3ro build)", "", false, false, false },
	{ RESTART_LSP, EDIT, "Restart Language Server", "Code: Restart Language Server", "", false, false, false },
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
	{ NEXT_TAB, VIEW, "Next Tab", "View: Next Tab", "primary+shift+]", false, false, true },
	{ PREV_TAB, VIEW, "Previous Tab", "View: Previous Tab", "primary+shift+[", false, false, false },
	{ TOGGLE_SIDEBAR, VIEW, "Sidebar", "View: Toggle Sidebar", "primary+b", false, false, true },
	{ TOGGLE_SEARCH, VIEW, "Search", "View: Toggle Search", "", false, false, false },
	{ TOGGLE_PROBLEMS, VIEW, "Problems", "View: Toggle Problems", "primary+j", false, false, false },
	{ TOGGLE_OUTPUT, VIEW, "Output", "View: Toggle Output", "primary+shift+j", false, false, false },
	{ CLEAR_OUTPUT, VIEW, "Clear Output", "View: Clear Output", "", false, false, false },
	{ RESET_LAYOUT, VIEW, "Reset Layout", "View: Reset Layout", "", false, false, false },
	{ TOGGLE_WRAP, VIEW, "Wrap Lines", "View: Toggle Wrap Lines", "", false, false, true },
	{ TOGGLE_WHITESPACE, VIEW, "Show Whitespace", "View: Cycle Show Whitespace", "", false, false, false },
	{ TOGGLE_INDENT_GUIDES, VIEW, "Indent Guides", "View: Toggle Indent Guides", "", false, false, false },
	{ ZOOM_IN, VIEW, "Zoom In", "View: Zoom In", "primary+=", false, false, true },
	{ ZOOM_OUT, VIEW, "Zoom Out", "View: Zoom Out", "primary+-", false, false, false },
	{ ZOOM_RESET, VIEW, "Reset Zoom", "View: Reset Zoom", "primary+0", false, false, false },
	{ DARK_THEME, VIEW, "Dark Theme", "View: Dark Theme", "", false, false, true },
	{ LIGHT_THEME, VIEW, "Light Theme", "View: Light Theme", "", false, false, false },
	{ FOLLOW_SYSTEM_THEME, VIEW, "Follow System Theme", "View: Follow System Theme", "", false, false, false },
	{ OPEN_SETTINGS, VIEW, "Settings…", "Settings: Open Settings…", "primary+,", false, false, true },
	{ OPEN_SETTINGS_FILE, VIEW, "Open Settings File", "Settings: Open Settings File", "", false, false, false },
	{ OPEN_THEMES, VIEW, "Open Themes File", "Settings: Open Themes File", "", false, false, false },
	{ OPEN_KEYMAP, VIEW, "Open Keymap File", "Settings: Open Keymap File", "", false, false, false },
	{ RELOAD_SETTINGS, VIEW, "Reload Settings", "Settings: Reload Settings", "", false, false, false },
};

<* Return the icon shown for workspace command `id` in menus and the command palette, or the zero Icon when none. *>
fn Icon command_icon(CommandId id) {
	switch (id) {
		case NEW_FILE:
		case NEW_FILE_IN_FOLDER: return qbui::icon(Lucide.FILE_PLUS);
		case NEW_FOLDER: return qbui::icon(Lucide.FOLDER_PLUS);
		case RENAME_FILE: return qbui::icon(Lucide.PENCIL);
		case DELETE_FILE: return qbui::icon(Lucide.TRASH_2);
		case REFRESH_FILES:
		case RELOAD_FILE: return qbui::icon(Lucide.REFRESH_CW);
		case OPEN_FILE: return qbui::icon(Lucide.FOLDER_OPEN);
		case OPEN_FOLDER: return qbui::icon(Lucide.FOLDER);
		case OPEN_RECENT: return qbui::icon(Lucide.CLOCK);
		case QUICK_OPEN_FILE: return qbui::icon(Lucide.SEARCH);
		case SAVE:
		case SAVE_AS:
		case SAVE_ALL: return qbui::icon(Lucide.SAVE);
		case CLOSE_TAB:
		case CLOSE_OTHER_TABS:
		case CLOSE_ALL_TABS:
		case CLOSE_WINDOW: return qbui::icon(Lucide.X);
		case COPY_RELATIVE_PATH: return qbui::icon(Lucide.COPY);
		case UNDO: return qbui::icon(Lucide.UNDO_2);
		case REDO: return qbui::icon(Lucide.REDO_2);
		case CUT: return qbui::icon(Lucide.SCISSORS);
		case COPY: return qbui::icon(Lucide.COPY);
		case PASTE: return qbui::icon(Lucide.CLIPBOARD);
		case FIND:
		case REPLACE:
		case PROJECT_SEARCH:
		case TOGGLE_SEARCH: return qbui::icon(Lucide.SEARCH);
		case FIND_NEXT: return qbui::icon(Lucide.CHEVRON_DOWN);
		case FIND_PREV: return qbui::icon(Lucide.CHEVRON_UP);
		case GO_TO_LINE: return qbui::icon(Lucide.HASH);
		case GO_TO_SYMBOL: return qbui::icon(Lucide.SQUARE_FUNCTION);
		case NAVIGATE_BACK: return qbui::icon(Lucide.ARROW_LEFT);
		case NAVIGATE_FORWARD: return qbui::icon(Lucide.ARROW_RIGHT);
		case TRIGGER_COMPLETION: return qbui::icon(Lucide.LIST);
		case GO_TO_DEFINITION: return qbui::icon(Lucide.EXTERNAL_LINK);
		case FIND_REFERENCES: return qbui::icon(Lucide.SEARCH);
		case RENAME_SYMBOL: return qbui::icon(Lucide.PENCIL);
		case CODE_ACTIONS: return qbui::icon(Lucide.CIRCLE_CHECK);
		case SIGNATURE_HELP: return qbui::icon(Lucide.SQUARE_FUNCTION);
		case SHOW_HOVER: return qbui::icon(Lucide.INFO);
		case NEXT_DIAGNOSTIC: return qbui::icon(Lucide.TRIANGLE_ALERT);
		case FORMAT_DOCUMENT: return qbui::icon(Lucide.FILE_CODE);
		case RUN_TESTS:
		case RUN_BUILD: return qbui::icon(Lucide.PLAY);
		case RESTART_LSP: return qbui::icon(Lucide.REFRESH_CW);
		case COMMAND_PALETTE: return qbui::icon(Lucide.COMMAND);
		case NEXT_TAB: return qbui::icon(Lucide.CHEVRON_RIGHT);
		case PREV_TAB: return qbui::icon(Lucide.CHEVRON_LEFT);
		case TOGGLE_SIDEBAR: return qbui::icon(Lucide.PANEL_LEFT);
		case TOGGLE_PROBLEMS: return qbui::icon(Lucide.TRIANGLE_ALERT);
		case TOGGLE_OUTPUT: return qbui::icon(Lucide.TERMINAL);
		case CLEAR_OUTPUT: return qbui::icon(Lucide.TRASH_2);
		case RESET_LAYOUT: return qbui::icon(Lucide.REFRESH_CW);
		case TOGGLE_WHITESPACE:
		case TOGGLE_INDENT_GUIDES: return qbui::icon(Lucide.EYE);
		case ZOOM_IN: return qbui::icon(Lucide.PLUS);
		case ZOOM_OUT: return qbui::icon(Lucide.MINUS);
		case ZOOM_RESET: return qbui::icon(Lucide.REFRESH_CW);
		case DARK_THEME: return qbui::icon(Lucide.MOON);
		case LIGHT_THEME: return qbui::icon(Lucide.SUN);
		case FOLLOW_SYSTEM_THEME: return qbui::icon(Lucide.SETTINGS);
		case OPEN_SETTINGS: return qbui::icon(Lucide.SETTINGS);
		case OPEN_SETTINGS_FILE:
		case OPEN_THEMES: return qbui::icon(Lucide.FILE_BRACES);
		case OPEN_KEYMAP: return qbui::icon(Lucide.KEY);
		case RELOAD_SETTINGS: return qbui::icon(Lucide.REFRESH_CW);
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
