module qbed_settings_test;
import qbed, qbui, qbui::entity, qbui::kit, std::os::env, std::time;

alias WorkspaceHandle = entity::Handle{qbed::Workspace};

const String[*] SETTINGS_TEST_FONTS = {
	"Menlo",
	"Helvetica",
	"DejaVu Sans Mono",
	"DejaVu Sans",
	"Consolas",
	"Segoe UI"
};

macro void @step(App* app) {
	app.frame();
	@pool() {
		Element* root = app.root_tree();
		if (root) qbui::layout(root, 1000, 640, tmem, &app.fonts);
	};
}

macro WorkspaceHandle @open_settings_ws(
	App* app,
	String config_dir,
	String path = "",
	String text = "",
	bool watch = false
) {
	app.init(mem);
	app.set_time((Duration)0);
	foreach (name : SETTINGS_TEST_FONTS) {
		if (@ok(app.load_system_font(name))) break;
	}
	WorkspaceHandle ws = qbed::create_workspace(
		app,
		path: path,
		text: text,
		enable_lsp: false,
		config_dir: config_dir,
		watch_settings: watch
	);
	qbed::Workspace* w = ws.get(app)!!;
	app.set_theme(w.settings.dark_theme, (Duration)0);
	app.follow_system_theme(w.settings.light_theme, w.settings.dark_theme);
	app.set_root(ws);
	entity::Handle{kit::Editor} ed = w.active_editor();
	if (ed.generation) app.set_focus(ed.index, ed.generation);
	@step(app);
	return ws;
}

macro void press_key(App* app, Key key, Modifiers mods = { }) {
	app.key({ .kind = KEY_DOWN, .key = key, .mods = mods });
	app.key({ .kind = KEY_UP, .key = key, .mods = mods });
	@step(app);
}

macro void press_primary(App* app, char ch, bool shift = false) {
	press_key(app, (Key)ch, { .cmd = env::DARWIN, .ctrl = !env::DARWIN, .shift = shift });
}

fn Element* find_line_element(Element* e, String target) {
	if (!e) return null;
	if (e.text == target) return e;
	for (Element* c = e.first_child; c; c = c.next) {
		Element* found = find_line_element(c, target);
		if (found) return found;
	}
	return null;
}

fn Color run_color_at(TextRun[] runs, sz offset) {
	foreach (r : runs) {
		if (offset >= r.start && offset < r.end) return r.color;
	}
	return { };
}

module qbed_settings_test @test;
import qbed, qbed::syntax, qbui, qbui::entity, qbui::kit, std::collections::list, std::io::file, std::io::path, std::thread, std::time;

fn void hex_color_parser_supports_short_long_and_alpha_and_rejects_bad_values() {
	test::eq(qbed::parse_hex_color("#abc")!!, (Color) { 0xaa, 0xbb, 0xcc, 255 });
	test::eq(qbed::parse_hex_color("#abc8")!!, (Color) { 0xaa, 0xbb, 0xcc, 0x88 });
	test::eq(qbed::parse_hex_color(" #3572B0 ")!!, (Color) { 0x35, 0x72, 0xb0, 255 });
	test::eq(qbed::parse_hex_color("#3572b030")!!, (Color) { 0x35, 0x72, 0xb0, 0x30 });

	test::@check(@catch(qbed::parse_hex_color("")) == qbed::BAD_COLOR);
	test::@check(@catch(qbed::parse_hex_color("3572b0")) == qbed::BAD_COLOR);
	test::@check(@catch(qbed::parse_hex_color("#12345")) == qbed::BAD_COLOR);
	test::@check(@catch(qbed::parse_hex_color("#zzzzzz")) == qbed::BAD_COLOR);

	@pool() {
		test::eq(qbed::format_hex_color(tmem, { 0x35, 0x72, 0xb0, 255 }), "#3572b0");
		test::eq(qbed::format_hex_color(tmem, { 0x35, 0x72, 0xb0, 0x30 }), "#3572b030");
	};
}

fn void default_themes_and_keymap_json_round_trip_without_warnings() {
	List{String} warnings;
	warnings.init(mem);
	defer {
		qbed::free_warnings(&warnings);
		warnings.free();
	}

	@pool() {
		String themes_json = qbed::format_default_themes_json(tmem);
		Theme light, dark;
		syntax::SyntaxPalette light_syn, dark_syn;
		test::@check(qbed::load_themes_json(themes_json, &light, &dark, &light_syn, &dark_syn, &warnings));
		test::eq(warnings.len(), 0);
		test::eq(light.background, qbed::LIGHT_THEME.background);
		test::eq(light.selection, qbed::LIGHT_THEME.selection);
		test::eq(light.shadow.color, qbed::LIGHT_THEME.shadow.color);
		test::eq(light.font_size.md, qbed::LIGHT_THEME.font_size.md);
		test::eq(dark.background, qbed::DARK_THEME.background);
		test::eq(dark.primary, qbed::DARK_THEME.primary);
		test::eq(dark.shadow.blur, qbed::DARK_THEME.shadow.blur);
		test::eq(light_syn.keyword, qbed::LIGHT_SYNTAX.keyword);
		test::eq(dark_syn.function, qbed::DARK_SYNTAX.function);

		String keymap_json = qbed::format_default_keymap_json(tmem);
		qbed::KeymapSettings km;
		km.init();
		defer km.free();
		test::@check(qbed::load_keymap_json(keymap_json, &km, &warnings));
		test::eq(warnings.len(), 0);
		foreach (spec : qbed::WORKSPACE_COMMANDS) {
			test::eq(km.commands[spec.id.ordinal], spec.keys);
		}
	};
}

fn void partial_themes_json_with_jsonc_comments_overrides_selected_keys_over_defaults() {
	String custom = `{
		// Custom dark accent and syntax keyword color
		"dark": {
			"primary": "#e06c75",
			"space": 6,
			"shadow": { "blur": 20, },
			"font_size": { "md": 14, },
			/* Syntax overrides */
			"syntax": {
				"keyword": "#ff79c6",
			},
		},
	}`;

	List{String} warnings;
	warnings.init(mem);
	defer {
		qbed::free_warnings(&warnings);
		warnings.free();
	}

	Theme light, dark;
	syntax::SyntaxPalette light_syn, dark_syn;
	test::@check(qbed::load_themes_json(custom, &light, &dark, &light_syn, &dark_syn, &warnings));
	test::eq(warnings.len(), 0);

	// Light section was omitted, so all light defaults remain intact.
	test::eq(light.background, qbed::LIGHT_THEME.background);
	test::eq(light_syn.keyword, qbed::LIGHT_SYNTAX.keyword);

	// Overridden dark keys took effect; omitted dark keys stayed at defaults.
	test::eq(dark.primary, (Color) { 0xe0, 0x6c, 0x75, 255 });
	test::eq(dark.background, qbed::DARK_THEME.background);
	test::eq(dark.space, 6f);
	test::eq(dark.shadow.blur, 20f);
	test::eq(dark.shadow.y, qbed::DARK_THEME.shadow.y);
	test::eq(dark.font_size.md, 14f);
	test::eq(dark.font_size.sm, qbed::DARK_THEME.font_size.sm);
	test::eq(dark_syn.keyword, (Color) { 0xff, 0x79, 0xc6, 255 });
	test::eq(dark_syn.string, qbed::DARK_SYNTAX.string);
}

fn void malformed_settings_files_report_warnings_and_keep_defaults_without_crashing() {
	List{String} warnings;
	warnings.init(mem);
	defer {
		qbed::free_warnings(&warnings);
		warnings.free();
	}

	Theme light, dark;
	syntax::SyntaxPalette light_syn, dark_syn;

	// Broken JSON syntax falls back cleanly to defaults.
	test::@check(!qbed::load_themes_json("{ invalid", &light, &dark, &light_syn, &dark_syn, &warnings));
	test::@check(warnings.len() == 1);
	test::eq(dark.primary, qbed::DARK_THEME.primary);

	// Non-object root is rejected cleanly.
	qbed::free_warnings(&warnings);
	test::@check(!qbed::load_themes_json("[1, 2, 3]", &light, &dark, &light_syn, &dark_syn, &warnings));
	test::@check(warnings.len() == 1);

	// Partial bad fields keep defaults for bad keys while still applying valid keys.
	qbed::free_warnings(&warnings);
	String mixed_themes = `{
		"dark": {
			"background": "#101216",
			"primary": "not-a-color",
			"space": -10,
			"bogus": 123
		}
	}`;
	test::@check(!qbed::load_themes_json(mixed_themes, &light, &dark, &light_syn, &dark_syn, &warnings));
	test::eq(warnings.len(), 3);
	test::eq(dark.background, (Color) { 0x10, 0x12, 0x16, 255 });
	test::eq(dark.primary, qbed::DARK_THEME.primary);
	test::eq(dark.space, qbed::DARK_THEME.space);

	// Bad keymap entries warn and preserve defaults for invalid entries while applying valid ones.
	qbed::free_warnings(&warnings);
	qbed::KeymapSettings km;
	km.init();
	defer km.free();
	String mixed_keymap = `{
		"commands": {
			"save": "primary+e",
			"open_file": "bogus+key",
			"no_such_command": "f2"
		},
		"editor": {
			"not+valid": "undo",
			"alt+d": "no_such_action",
			"alt+k": "delete_word_right"
		}
	}`;
	test::@check(!qbed::load_keymap_json(mixed_keymap, &km, &warnings));
	test::eq(warnings.len(), 4);
	test::eq(km.commands[qbed::CommandId.SAVE.ordinal], "primary+e");
	test::eq(km.commands[qbed::CommandId.OPEN_FILE.ordinal], "primary+o");
	test::eq(km.editor_overrides.len(), 1);
	test::eq(km.editor_overrides[0].action, kit::EditorAction.DELETE_WORD_RIGHT);
}

fn void workspace_loads_custom_themes_and_keymap_and_reloads_on_external_change() {
	@pool() {
		path::Path cfg = path::temp_directory(tmem)!!.tappend("qbed_step7_settings_live")!!;
		if (path::exists(cfg)) (void)path::rmtree(cfg);
		path::mkdir(cfg, recursive: true)!!;
		defer (void)path::rmtree(cfg);

		path::Path themes_path = cfg.tappend(qbed::THEMES_FILE_NAME)!!;
		path::Path keymap_path = cfg.tappend(qbed::KEYMAP_FILE_NAME)!!;

		file::save(
			themes_path,
			`{
				"dark": {
					"background": "#111318",
					"primary": "#e06c75",
					"syntax": { "keyword": "#ff79c6" }
				}
			}`
		)!!;
		file::save(
			keymap_path,
			`{
				"commands": {
					"toggle_sidebar": "primary+l",
					"undo": "primary+u"
				},
				"editor": {
					"alt+d": "delete_word_right"
				}
			}`
		)!!;

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_settings_test::@open_settings_ws(
			&app,
			cfg,
			path: "demo.c3",
			text: "fn void main() {}\n",
			watch: true
		);

		// Loaded custom dark theme and syntax keyword color apply immediately.
		test::eq(app.theme.background, (Color) { 0x11, 0x13, 0x18, 255 });
		test::eq(app.theme.primary, (Color) { 0xe0, 0x6c, 0x75, 255 });
		Element* code_line = qbed_settings_test::find_line_element(app.root_tree(), "fn void main() {}");
		test::@check(code_line != null);
		test::eq(qbed_settings_test::run_color_at(code_line.runs, 0), (Color) { 0xff, 0x79, 0xc6, 255 });

		// Custom keymap: primary+b no longer toggles sidebar, primary+l does.
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
		qbed_settings_test::press_primary(&app, 'b');
		test::@check(qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));
		qbed_settings_test::press_primary(&app, 'l');
		test::@check(!qbed::dock_panel_showing(ws.get(&app)!!.dock.get(&app)!!, qbed::PANEL_FILES));

		// Custom editor command rebind: primary+u runs Undo, primary+z does not.
		app.text({ .kind = TEXT, .text = "X" });
		qbed_settings_test::@step(&app);
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "Xfn void main() {}\n");
		qbed_settings_test::press_primary(&app, 'z');
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "Xfn void main() {}\n");
		qbed_settings_test::press_primary(&app, 'u');
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), "fn void main() {}\n");

		// Custom editor binding: alt+d deletes the word right of the caret ("fn").
		qbed_settings_test::press_key(&app, (Key)'d', { .alt = true });
		test::eq(ws.get(&app)!!.active_editor().get(&app)!!.text(tmem), " void main() {}\n");

		// Command palette reflects the custom shortcut for Toggle Sidebar.
		qbed_settings_test::press_primary(&app, 'p', shift: true);
		kit::CommandPalette* pal = ws.get(&app)!!.palette.get(&app)!!;
		bool found_sidebar = false;
		foreach (item : pal.items) {
			if (item.label == "View: Toggle Sidebar") {
				test::eq(item.shortcut, "primary+l");
				found_sidebar = true;
			}
		}
		test::@check(found_sidebar);
		qbed_settings_test::press_key(&app, ESCAPE);

		// External edit to themes.json reloads automatically via the config-folder file watch.
		test::@check((ulong)ws.get(&app)!!.settings_watch != 0);
		file::save(themes_path, `{ "dark": { "primary": "#98c379" } }`)!!;
		Color expected_primary = { 0x98, 0xc3, 0x79, 255 };
		for (int i = 0; i < 200 && app.theme.primary != expected_primary; i++) {
			thread::sleep_ms(20);
			if (app.needs_frame()) qbed_settings_test::@step(&app);
		}
		test::eq(app.theme.primary, expected_primary);
		test::eq(app.theme.background, qbed::DARK_THEME.background);
		test::eq(ws.get(&app)!!.status, "Reloaded settings");
		test::@check(!ws.get(&app)!!.status_error);

		// Writing malformed JSON reports an error without crashing and falls back to defaults.
		file::save(themes_path, `{ broken`)!!;
		for (int i = 0; i < 200 && !ws.get(&app)!!.status_error; i++) {
			thread::sleep_ms(20);
			if (app.needs_frame()) qbed_settings_test::@step(&app);
		}
		test::eq(app.theme.primary, qbed::DARK_THEME.primary);
		test::@check(ws.get(&app)!!.status_error);
		test::@check(ws.get(&app)!!.output.str_view().contains("themes.json: invalid JSON"));
	};
}

fn void open_settings_file_creates_defaults_and_saving_it_reloads_immediately() {
	@pool() {
		path::Path cfg = path::temp_directory(tmem)!!.tappend("qbed_step7_open_and_save")!!;
		if (path::exists(cfg)) (void)path::rmtree(cfg);
		path::mkdir(cfg, recursive: true)!!;
		defer (void)path::rmtree(cfg);

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_settings_test::@open_settings_ws(&app, cfg, path: "note.txt", text: "hi\n");

		Cx cx = { .app = &app, .entity = ws.index };
		ws.get(&app)!!.open_settings_file(&cx, qbed::THEMES_FILE_NAME);
		qbed_settings_test::@step(&app);

		path::Path expected = cfg.tappend(qbed::THEMES_FILE_NAME)!!;
		test::@check(file::exists(expected));
		test::eq(qbed::file_name(ws.get(&app)!!.active_path()), qbed::THEMES_FILE_NAME);

		// Replace the open themes.json buffer with a custom dark primary and save it with primary+s.
		ws.get(&app)!!.active_editor().@change(&app ; kit::Editor* ed) {
			ed.set_text(`{ "dark": { "primary": "#d19a66" } }`);
		};
		qbed_settings_test::@step(&app);
		qbed_settings_test::press_primary(&app, 's');

		test::eq(app.theme.primary, (Color) { 0xd1, 0x9a, 0x66, 255 });
		test::eq(ws.get(&app)!!.status, "Settings reloaded");
		test::@check(!ws.get(&app)!!.status_error);
	};
}

fn void settings_modal_opens_switches_tabs_and_closes_on_escape() {
	@pool() {
		path::Path cfg = path::temp_directory(tmem)!!.tappend("qbed_step7_modal")!!;
		if (path::exists(cfg)) (void)path::rmtree(cfg);
		path::mkdir(cfg, recursive: true)!!;
		defer (void)path::rmtree(cfg);

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_settings_test::@open_settings_ws(&app, cfg, path: "demo.c3", text: "module demo;\n");

		// Cmd/Ctrl+, opens the Settings modal on the Appearance tab.
		qbed_settings_test::press_primary(&app, ',');
		test::@check(ws.get(&app)!!.settings_open);
		test::eq(ws.get(&app)!!.settings_tab, (usz)0);
		test::@check(qbed_settings_test::find_line_element(app.root_tree(), "Settings") != null);
		test::@check(qbed_settings_test::find_line_element(app.root_tree(), "Theme Mode") != null);

		// Switching to Keymap and Files tabs renders each section cleanly.
		Cx cx = { .app = &app, .entity = ws.index };
		ws.get(&app)!!.select_settings_tab(&cx, 1);
		(void)ws.notify(&app);
		qbed_settings_test::@step(&app);
		test::@check(qbed_settings_test::find_line_element(app.root_tree(), "toggle_sidebar") != null);

		ws.get(&app)!!.select_settings_tab(&cx, 2);
		(void)ws.notify(&app);
		qbed_settings_test::@step(&app);
		test::@check(qbed_settings_test::find_line_element(app.root_tree(), "Configuration Folder") != null);

		// Escape closes the modal and returns focus cleanly.
		qbed_settings_test::press_key(&app, ESCAPE);
		test::@check(!ws.get(&app)!!.settings_open);
	};
}

fn void theme_presets_load_merge_and_warn_on_unknown() {
	@pool() {
		// All built-in presets are distinct and resolve by id.
		test::@check(qbed::THEME_PRESETS.len >= 5);
		for (usz i = 0; i < qbed::THEME_PRESETS.len; i++) {
			qbed::ThemePreset? found = qbed::find_theme_preset(qbed::THEME_PRESETS[i].id);
			test::@check(@ok(found));
			for (usz j = i + 1; j < qbed::THEME_PRESETS.len; j++) {
				test::@check(qbed::THEME_PRESETS[i].dark.background != qbed::THEME_PRESETS[j].dark.background);
			}
		}

		path::Path cfg = path::temp_directory(tmem)!!.tappend("qbed_step7_presets")!!;
		if (path::exists(cfg)) (void)path::rmtree(cfg);
		path::mkdir(cfg, recursive: true)!!;
		defer (void)path::rmtree(cfg);

		path::Path themes_path = cfg.tappend(qbed::THEMES_FILE_NAME)!!;
		file::save(themes_path, `{
				"preset": "catppuccin",
				"dark": { "primary": "#ff00aa" }
			}`)!!;

		qbed::Settings settings;
		defer settings.free();
		List{String} warnings;
		warnings.init(mem);
		defer {
			qbed::free_warnings(&warnings);
			warnings.free();
		}
		settings.init(cfg);
		settings.reload(&warnings);
		test::eq(warnings.len(), 0);
		test::eq(settings.theme_preset, "catppuccin");
		qbed::ThemePreset cat = qbed::find_theme_preset("catppuccin")!!;
		test::eq(settings.dark_theme.background, cat.dark.background);
		test::eq(settings.light_theme.background, cat.light.background);
		test::eq(settings.dark_syntax.keyword, cat.dark_syntax.keyword);
		test::eq(settings.dark_theme.primary, (Color) { 0xff, 0x00, 0xaa, 255 });

		// Unknown preset logs a warning and falls back to the default preset.
		qbed::free_warnings(&warnings);
		file::save(themes_path, `{ "preset": "nonexistent" }`)!!;
		settings.reload(&warnings);
		test::eq(settings.theme_preset, "default");
		test::eq(settings.dark_theme.background, qbed::DARK_THEME.background);
		test::@check(warnings.len() == 1);
		test::@check(warnings[0].contains("unknown preset"));
	};
}

fn void selecting_theme_preset_in_workspace_applies_live_and_persists() {
	@pool() {
		path::Path cfg = path::temp_directory(tmem)!!.tappend("qbed_step7_select_preset")!!;
		if (path::exists(cfg)) (void)path::rmtree(cfg);
		path::mkdir(cfg, recursive: true)!!;
		defer (void)path::rmtree(cfg);

		App app;
		defer app.free();
		WorkspaceHandle ws = qbed_settings_test::@open_settings_ws(&app, cfg, path: "demo.c3", text: "module demo;\n");

		Cx cx = { .app = &app, .entity = ws.index };
		// Select Tokyo Night (index 2).
		ws.get(&app)!!.select_theme_preset(&cx, 2);
		(void)ws.notify(&app);
		qbed_settings_test::@step(&app);

		qbed::ThemePreset tokyo = qbed::find_theme_preset("tokyo_night")!!;
		test::eq(ws.get(&app)!!.settings.theme_preset, "tokyo_night");
		test::eq(app.theme.background, tokyo.dark.background);
		test::eq(ws.get(&app)!!.settings.dark_syntax.keyword, tokyo.dark_syntax.keyword);

		// themes.json was created with just the preset key so it persists across restarts.
		path::Path themes_path = cfg.tappend(qbed::THEMES_FILE_NAME)!!;
		test::@check(file::exists(themes_path));
		String saved = (String)file::load(tmem, themes_path)!!;
		test::@check(saved.contains(`"preset": "tokyo_night"`));

		// When a user has custom overrides in themes.json, clicking a preset does not overwrite them.
		String custom = `{ "preset": "tokyo_night", "dark": { "primary": "#123456" } }`;
		file::save(themes_path, custom)!!;
		ws.get(&app)!!.select_theme_preset(&cx, 4); // Nord
		(void)ws.notify(&app);
		qbed_settings_test::@step(&app);
		test::eq(ws.get(&app)!!.settings.theme_preset, "nord");
		test::eq((String)file::load(tmem, themes_path)!!, custom);
	};
}
