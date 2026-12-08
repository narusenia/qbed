// Workspace session persistence (`session.json`): remembers open folder, tabs, active tab and caret offsets across launches.
module qbed;
import qbed::logging, qbui, qbui::kit, std::collections::list, std::collections::object, std::encoding::json, std::io::file, std::io::path;

<* File name of the saved workspace session inside qbed's config folder. *>
const String SESSION_FILE_NAME = "session.json";

<* Maximum tabs persisted in `session.json`. *>
const sz MAX_SESSION_TABS = 64;

<* Maximum recent folders or recent files remembered in `session.json`. *>
const sz MAX_RECENT_ITEMS = 20;

<* One item shown in the Open Recent picker (`PaletteMode.RECENT`). *>
struct RecentEntry {
	String path; // heap-owned path on disk
	bool is_dir;
}

<* One persisted open document tab inside `SessionData`. *>
struct SessionTab {
	String path; // heap-owned file path
	sz caret; // saved primary caret byte offset
}

<* Persisted workspace session restored when qbed launches with no command-line arguments. *>
struct SessionData {
	String root_dir; // heap-owned folder path, or empty when none
	String active_path; // heap-owned path of the active tab, or empty
	List{SessionTab} tabs;
	List{String} recent_folders;
	List{String} recent_files;
}

<* Initialize an empty `SessionData` using `mem`. *>
fn void SessionData.init(&self) {
	*self = { };
	self.tabs.init(mem);
	self.recent_folders.init(mem);
	self.recent_files.init(mem);
}

<* Free all heap memory owned by `self`. *>
fn void SessionData.free(&self) {
	if (self.root_dir.ptr) self.root_dir.free(mem);
	if (self.active_path.ptr) self.active_path.free(mem);
	foreach (&t : self.tabs) {
		if (t.path.ptr) t.path.free(mem);
	}
	self.tabs.free();
	clear_string_list(&self.recent_folders);
	self.recent_folders.free();
	clear_string_list(&self.recent_files);
	self.recent_files.free();
	*self = { };
}

<* Free all heap paths inside `list` and clear it. *>
fn void clear_recent_entries(List{RecentEntry}* list) {
	foreach (&e : *list) {
		if (e.path.ptr) e.path.free(mem);
	}
	list.clear();
}

<*
 Insert or promote `item_path` to the front of MRU `list`, deduplicating canonically and capping at `MAX_RECENT_ITEMS`.
*>
fn void record_recent_path(List{String}* list, String item_path) {
	if (!item_path.len) return;
	@pool() {
		String key = canonical_file_key(tmem, item_path);
		if (!key.len) return;
		for (sz i = list.len() - 1; i >= 0; i--) {
			if (canonical_file_key(tmem, (*list)[i]) == key) {
				if ((*list)[i].ptr) (*list)[i].free(mem);
				list.remove_at(i);
			}
		}
		list.insert_at(0, item_path.copy(mem));
		while (list.len() > MAX_RECENT_ITEMS) {
			String dropped = list.pop()!!;
			if (dropped.ptr) dropped.free(mem);
		}
	};
}

<* Seed `self`'s recent folders and files from `session` plus any initially opened folder or file. *>
fn void Workspace.load_recent_history(&self, SessionData* session) {
	if (session) {
		for (sz i = session.recent_folders.len() - 1; i >= 0; i--) {
			record_recent_path(&self.recent_folders, session.recent_folders[i]);
		}
		for (sz i = session.recent_files.len() - 1; i >= 0; i--) {
			record_recent_path(&self.recent_files, session.recent_files[i]);
		}
	}
	if (self.root_dir.len) record_recent_path(&self.recent_folders, self.root_dir);
	foreach (&tab : self.tabs) {
		if (tab.path.len) record_recent_path(&self.recent_files, tab.path);
	}
}

<* Open the CommandPalette in RECENT mode listing existing recent folders and files. *>
fn void Workspace.open_recent_picker(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.palette_open(cx) && self.palette_mode == RECENT) {
		close_palette(self, cx);
		restore_editor_focus(self, cx);
		return;
	}
	clear_recent_entries(&self.palette_recent);
	foreach (dir : self.recent_folders) {
		if (dir.len && file::is_dir(dir)) {
			self.palette_recent.push({ .path = dir.copy(mem), .is_dir = true });
		}
	}
	foreach (fp : self.recent_files) {
		if (fp.len && file::exists(fp) && !file::is_dir(fp)) {
			self.palette_recent.push({ .path = fp.copy(mem), .is_dir = false });
		}
	}
	@pool() {
		kit::PaletteItem[] items = mem::temp_array(kit::PaletteItem, self.palette_recent.len());
		foreach (i, &entry : self.palette_recent) {
			String name = file_name(entry.path);
			String parent = directory_of(entry.path);
			String detail = entry.is_dir ? (parent.len ? string::tformat("Folder · %s", parent) : "Folder") : parent;
			items[i] = {
				.label = name,
				.detail = detail,
				.icon = entry.is_dir ? qbui::icon(Lucide.FOLDER) : kit::file_icon(name),
			};
		}
		self.palette_mode = RECENT;
		self.palette.@change(cx ; kit::CommandPalette* pal) {
			pal.open_items(
				cx,
				items,
				placeholder: "Open recent folder or file…",
				empty_message: "No recent folders or files"
			);
		};
	};
}

<* Path to `session.json` inside `config_dir` (or the default OS config folder when empty), allocated in `allocator`. *>
fn String? session_file_path(
	Allocator allocator,
	String config_dir = ""
) => settings_file_path(allocator, SESSION_FILE_NAME, config_dir);

<* Serialize `session` as readable JSON allocated in `allocator`. *>
fn String format_session_json(Allocator allocator, SessionData* session) {
	DString out;
	out.init(allocator);
	out.append("{\n  \"root_dir\": ");
	append_json_escaped(&out, session.root_dir);
	out.append(",\n  \"active_path\": ");
	append_json_escaped(&out, session.active_path);
	out.append(",\n  \"tabs\": [\n");
	sz count = session.tabs.len() < MAX_SESSION_TABS ? session.tabs.len() : MAX_SESSION_TABS;
	for (sz i = 0; i < count; i++) {
		SessionTab* t = &session.tabs[i];
		out.append("    { \"path\": ");
		append_json_escaped(&out, t.path);
		out.appendf(", \"caret\": %d }%s\n", t.caret, i + 1 < count ? "," : "");
	}
	out.append("  ],\n  \"recent_folders\": [\n");
	append_json_string_array(&out, session.recent_folders.array_view(), MAX_RECENT_ITEMS);
	out.append("  ],\n  \"recent_files\": [\n");
	append_json_string_array(&out, session.recent_files.array_view(), MAX_RECENT_ITEMS);
	out.append("  ]\n}\n");
	String copy = out.str_view().copy(allocator);
	out.free();
	return copy;
}

<* Parse `session.json` content into `out` (resetting `out` first); returns false when invalid JSON or wrong shape. *>
fn bool parse_session_json(String text, SessionData* out) {
	out.free();
	out.init();
	if (!text.len) return false;
	@pool() {
		Object*? root = json::tparse(text, JSONC);
		if (catch root) return false;
		if (!root.is_map()) return false;
		if (try rd = root.get_string("root_dir")) replace_string(&out.root_dir, rd);
		if (try ap = root.get_string("active_path")) replace_string(&out.active_path, ap);
		if (try arr = root.get("tabs") && arr.is_array()) {
			sz n = (sz)arr.get_len();
			if (n > MAX_SESSION_TABS) n = MAX_SESSION_TABS;
			for (sz i = 0; i < n; i++) {
				Object*? item = arr.get_at(i);
				if (catch item) continue;
				if (!item.is_map()) continue;
				String? p = item.get_string("path");
				if (catch p) continue;
				if (!p.len) continue;
				long caret = item.get_long("caret") ?? 0;
				if (caret < 0) caret = 0;
				out.tabs.push({ .path = p.copy(mem), .caret = (sz)caret });
			}
		}
		parse_json_string_array(root, "recent_folders", &out.recent_folders, MAX_RECENT_ITEMS);
		parse_json_string_array(root, "recent_files", &out.recent_files, MAX_RECENT_ITEMS);
	};
	return true;
}

<* Read and parse `session.json` from `file_path` (or qbed's config folder when empty) into `out`. *>
fn bool load_session_file(SessionData* out, String file_path = "") {
	out.free();
	out.init();
	@pool() {
		String target = file_path;
		if (!target.len) {
			String? default_path = session_file_path(tmem);
			if (catch default_path) return false;
			target = default_path;
		}
		char[]? raw = file::load_temp(target);
		if (catch raw) return false;
		return parse_session_json((String)raw, out);
	};
}

<* Snapshot `ws`'s open folder, saved tabs, active tab and carets into `file_path` (or `session.json`). *>
fn bool save_workspace_session(Workspace* ws, App* app, String file_path = "") {
	if (!ws) return false;
	SessionData data;
	data.init();
	defer data.free();

	if (ws.root_dir.len) replace_string(&data.root_dir, ws.root_dir);
	String active = ws.active_path();
	if (active.len) replace_string(&data.active_path, active);
	foreach (&tab : ws.tabs) {
		if (!tab.path.len) continue;
		sz caret = 0;
		if (try ed = tab.editor.get(app)) caret = ed.caret();
		data.tabs.push({ .path = tab.path.copy(mem), .caret = caret });
	}
	foreach (dir : ws.recent_folders) {
		if (dir.len) data.recent_folders.push(dir.copy(mem));
	}
	foreach (fp : ws.recent_files) {
		if (fp.len) data.recent_files.push(fp.copy(mem));
	}

	@pool() {
		String target = file_path;
		if (!target.len) {
			String? default_path = session_file_path(tmem, ws.settings ? ws.settings.config_dir : "");
			if (catch err = default_path) {
				logging::warn("cannot locate config directory for session: %s", err);
				return false;
			}
			target = default_path;
		}
		String parent = directory_of(target);
		if (parent.len) {
			if (try dir = path::tnew(parent)) (void)path::mkdir(dir, recursive: true);
		}
		String json_text = format_session_json(tmem, &data);
		if (catch err = file::save(target, json_text)) {
			logging::warn("cannot save session to %s: %s", target, err);
			return false;
		}
		return true;
	};
}

fn void clear_string_list(List{String}* list) @private {
	foreach (s : *list) {
		if (s.ptr) s.free(mem);
	}
	list.clear();
}

fn void append_json_string_array(DString* out, String[] items, sz limit) @private {
	sz count = items.len < limit ? items.len : limit;
	for (sz i = 0; i < count; i++) {
		out.append("    ");
		append_json_escaped(out, items[i]);
		out.append(i + 1 < count ? ",\n" : "\n");
	}
}

fn void parse_json_string_array(Object* root, String key, List{String}* out, sz limit) @private {
	if (try arr = root.get(key) && arr.is_array()) {
		sz n = (sz)arr.get_len();
		if (n > limit) n = limit;
		for (sz i = 0; i < n; i++) {
			Object*? item = arr.get_at(i);
			if (catch item) continue;
			if (!item.is_string() || !item.s.len) continue;
			out.push(item.s.copy(mem));
		}
	}
}

fn void append_json_escaped(DString* out, String s) @private {
	out.append_char('"');
	foreach (char c : s) {
		switch (c) {
			case '"': out.append(`\"`);
			case '\\': out.append(`\\`);
			case '\n': out.append(`\n`);
			case '\r': out.append(`\r`);
			case '\t': out.append(`\t`);
			default: out.append_char(c);
		}
	}
	out.append_char('"');
}
