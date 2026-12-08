// Workspace session persistence (`session.json`): remembers open folder, tabs, active tab and caret offsets across launches.
module qbed;
import qbed::logging, qbui, qbui::kit, std::collections::list, std::collections::object, std::encoding::json, std::io::file, std::io::path;

<* File name of the saved workspace session inside qbed's config folder. *>
const String SESSION_FILE_NAME = "session.json";

<* Maximum tabs persisted in `session.json`. *>
const sz MAX_SESSION_TABS = 64;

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
}

<* Initialize an empty `SessionData` using `mem`. *>
fn void SessionData.init(&self) {
	*self = { };
	self.tabs.init(mem);
}

<* Free all heap memory owned by `self`. *>
fn void SessionData.free(&self) {
	if (self.root_dir.ptr) self.root_dir.free(mem);
	if (self.active_path.ptr) self.active_path.free(mem);
	foreach (&t : self.tabs) {
		if (t.path.ptr) t.path.free(mem);
	}
	self.tabs.free();
	*self = { };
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
