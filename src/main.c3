// Entry point, command-line workspace/file loading, session restore, and monospace font selection for qbed.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::entity, std::collections::list, std::io, std::io::file, std::io::path;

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
 Initial workspace folder and files loaded from command-line arguments; all non-empty strings are owned by the caller.
*>
struct StartupTarget {
	String root_dir; // non-empty when a directory argument is given
	String path; // first file argument path when given
	String text; // contents of the first file argument
	List{String} extra_paths; // additional file arguments beyond the first
}

<* Free any heap strings owned by `target` in `allocator`. *>
fn void StartupTarget.free(&self, Allocator allocator) {
	if (self.root_dir.ptr) self.root_dir.free(allocator);
	if (self.path.ptr) self.path.free(allocator);
	if (self.text.ptr) self.text.free(allocator);
	foreach (p : self.extra_paths) {
		if (p.ptr) p.free(allocator);
	}
	self.extra_paths.free();
	*self = { };
}

<*
 Inspect `args[1..]` into `allocator`: directories open as `root_dir`, the first file loads into `path`/`text`, and
 additional files are collected into `extra_paths`. Fails with the underlying file fault when a file cannot be read.
*>
fn StartupTarget? load_startup_target(Allocator allocator, String[] args) {
	StartupTarget out;
	if (args.len <= 1) return out;
	out.extra_paths.init(allocator);
	defer catch out.free(allocator);

	for (sz i = 1; i < args.len; i++) {
		String arg = args[i];
		if (file::is_dir(arg)) {
			if (!out.root_dir.len) out.root_dir = resolve_path(allocator, arg);
			continue;
		}
		if (!out.path.len) {
			char[] data = file::load(allocator, arg)!;
			out.path = resolve_path(allocator, arg);
			out.text = (String)data;
		} else {
			if (!file::exists(arg)) return io::FILE_NOT_FOUND~;
			out.extra_paths.push(resolve_path(allocator, arg));
		}
	}
	return out;
}

<* Load `preferred` (if non-empty) or the first available monospace font from MONOSPACE_FONTS, or 0 when none exists. *>
fn FontId load_editor_font(App* app, String preferred = "") {
	if (preferred.len) {
		if (try id = app.add_system_font(preferred)) {
			logging::info("loaded configured monospace font %s", preferred);
			return id;
		}
		logging::warn("configured font_family %s not found; trying defaults", preferred);
	}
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
		io::eprintfn("qbed: cannot open %s: %s", args.len > 1 ? args[1] : "", err);
		return 1;
	}
	defer target.free(mem);

	App app;
	app.init(mem);
	defer app.free();
	app.draw_context_menus();

	SessionData saved_session;
	saved_session.init();
	defer saved_session.free();

	bool has_cli = target.root_dir.len > 0 || target.path.len > 0 || target.extra_paths.len() > 0;
	entity::Handle{Workspace} ws;
	@pool() {
		String cfg_dir = config_dir_path(tmem) ?? "";
		String pref_font = "";
		sz pref_tab_width = 4;
		if (cfg_dir.len) {
			Settings probe;
			probe.init(cfg_dir);
			defer probe.free();
			List{String} probe_warn;
			probe_warn.init(mem);
			defer {
				free_warnings(&probe_warn);
				probe_warn.free();
			}
			(void)probe.reload(&probe_warn);
			if (probe.editor.font_family.len) pref_font = probe.editor.font_family.tcopy();
			pref_tab_width = probe.editor.tab_width;
		}
		FontId mono = load_editor_font(&app, pref_font);
		if (app.fonts.loaded && pref_tab_width > 0) app.set_tab_stop(mono, (float)pref_tab_width);

		String startup_root = target.root_dir;
		if (cfg_dir.len) {
			String sp = session_file_path(tmem, cfg_dir) ?? "";
			if (sp.len && load_session_file(&saved_session, sp)) {
				if (!has_cli && saved_session.root_dir.len && file::is_dir(saved_session.root_dir)) {
					startup_root = saved_session.root_dir;
				}
			}
		}

		String saved_layout = read_layout_file(tmem);
		ws = create_workspace(
			&app,
			mono,
			path: target.path,
			text: target.text,
			root_dir: startup_root,
			layout_json: saved_layout,
			config_dir: cfg_dir,
			watch_settings: cfg_dir.len > 0,
			watch_workspace: startup_root.len > 0,
			enable_git: startup_root.len > 0
		);
		Workspace* w = ws.get(&app)!!;
		w.load_recent_history(&saved_session);
		app.follow_system_theme(w.settings.light_theme, w.settings.dark_theme);
		WindowOptions opts = {
			.title = window_title(target.path, tmem, startup_root),
			.width = 1200,
			.height = 800,
			.min_width = 480,
			.min_height = 320,
			.titlebar = kit::title_bar_frame(),
			.traffic_lights = kit::TRAFFIC_LIGHTS,
		};
		if (catch app.open_window(opts, ws)) return 1;

		if (target.extra_paths.len() > 0) {
			ws.@update(&app ; cx, wk) {
				foreach (extra : target.extra_paths) (void)wk.open_file(cx, extra);
			};
		} else if (!has_cli && saved_session.tabs.len() > 0) {
			ws.@update(&app ; cx, wk) {
				foreach (&st : saved_session.tabs) {
					if (!file::exists(st.path)) continue;
					if (wk.open_file(cx, st.path)) {
						Tab* opened = wk.active_tab();
						if (opened && st.caret > 0) {
							opened.editor.@change(cx ; kit::Editor* ed) {
								sz clamped = st.caret <= ed.buffer.text.len() ? st.caret : ed.buffer.text.len();
								ed.select(clamped, clamped);
							};
						}
					}
				}
				if (saved_session.active_path.len) {
					sz active_idx = find_tab_by_canonical_path(wk, saved_session.active_path);
					if (active_idx >= 0) wk.select_tab(cx, (usz)active_idx);
				}
			};
		}
		if (startup_root.len > 0) {
			ws.@update(&app ; cx, wk) {
				schedule_git_refresh(wk, cx);
			};
		}
	};
	entity::Handle{kit::Editor} ed = ws.get(&app)!!.active_editor();
	if (ed.generation) app.focus(ed);
	app.run();
	if (try w = ws.get(&app)) {
		if (try d = w.dock.get(&app)) (void)save_dock_layout(d);
		(void)save_workspace_session(w, &app);
	}
	return 0;
}
