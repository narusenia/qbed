// User-editable JSONC settings files (`themes.json` and `keymap.json`), defaults, validation and change detection.
module qbed;
import qbed::logging, qbed::syntax, qbui, qbui::keymap, qbui::kit, std::collections::list, std::collections::object, std::encoding::json, std::io::file, std::io::path, std::os::env, std::time;

<* File name of the general editor settings file inside qbed's config folder. *>
const String SETTINGS_FILE_NAME = "settings.json";

<* File name of the theme settings file inside qbed's config folder. *>
const String THEMES_FILE_NAME = "themes.json";

<* File name of the keymap settings file inside qbed's config folder. *>
const String KEYMAP_FILE_NAME = "keymap.json";

<* Default maximum file size in MiB opened without warning. *>
const long DEFAULT_MAX_FILE_MB = 10;

<* How invisible whitespace characters are visualized in code editors. *>
enum WhitespaceMode : (String key_name, String label) {
	NONE { "none", "Off" },
	TABS { "tabs", "Tabs & Trailing" },
	ALL { "all", "All" },
}

<* General editor settings loaded from `settings.json` over C3 defaults. *>
struct EditorConfig {
	String font_family; // heap-owned preferred monospace font family; empty = built-in MONOSPACE_FONTS
	float font_size; // code font size in logical pixels (8..36)
	float line_height; // line height multiplier (1.0..3.0)
	sz tab_width; // tab stop and indent width in spaces (1..16)
	bool insert_spaces; // true = indent actions insert spaces; false = insert `\t`
	bool wrap; // soft-wrap long lines to editor width
	WhitespaceMode show_whitespace; // highlight tabs, trailing spaces, or all spaces
	bool format_on_save; // run `c3fmt` on C3 files when saving
	long max_file_mb; // warn/refuse opening files larger than this limit (1..100 MiB)
}

<* Return default C3 `EditorConfig` values (with no heap allocations). *>
fn EditorConfig default_editor_config(
) => {
	.font_size = EDITOR_FONT_SIZE,
	.line_height = EDITOR_LINE_HEIGHT,
	.tab_width = 4,
	.insert_spaces = false,
	.wrap = true,
	.show_whitespace = NONE,
	.format_on_save = false,
	.max_file_mb = DEFAULT_MAX_FILE_MB,
};

<* Free any heap strings owned by `self` and reset to defaults. *>
fn void EditorConfig.free(&self) {
	if (self.font_family.ptr) self.font_family.free(mem);
	*self = default_editor_config();
}

<* Maximum size in bytes read for a single settings file. *>
const long MAX_SETTINGS_FILE_BYTES = 1 << 20;

// c3fmt off: c3fmt 0.3.4 does not know `excuse` and indents it
<* A hex color string does not match `#RGB`, `#RGBA`, `#RRGGBB` or `#RRGGBBAA`. *>
excuse BAD_COLOR;
// c3fmt on

<* One user override from the `"editor"` section of `keymap.json`. *>
struct EditorKeyOverride {
	Chord chord;
	bool unbind; // true when the chord was mapped to "" or null
	kit::TextAction action;
}

<* Active workspace command chords and editor key overrides loaded from `keymap.json` over C3 defaults. *>
struct KeymapSettings {
	String[CommandId::len] commands; // heap-owned chord per CommandId, or empty when unbound
	bool[CommandId::len] command_overridden; // true when set explicitly by keymap.json
	List{EditorKeyOverride} editor_overrides;
}

<* Snapshot of a settings file on disk used to detect external changes. *>
struct FileStamp {
	bool exists;
	long size;
	Time mtime;
	ulong hash;
}

<* Loaded light/dark UI themes, syntax palettes, keymaps and disk stamps for a workspace. *>
struct Settings {
	String config_dir; // heap path of the config folder; empty when running isolated in tests
	String theme_preset; // heap id of the active built-in ThemePreset (defaults to "default")
	Theme light_theme;
	Theme dark_theme;
	syntax::SyntaxPalette light_syntax;
	syntax::SyntaxPalette dark_syntax;
	EditorConfig editor;
	KeymapSettings keymap;
	List{keymap::Binding{kit::TextAction}} default_editor_keys;
	FileStamp settings_stamp;
	FileStamp themes_stamp;
	FileStamp keymap_stamp;
}

struct EditorActionName @private {
	String name;
	kit::TextAction action;
}

const EditorActionName[*] EDITOR_ACTION_NAMES @private = {
	{ "left", LEFT },
	{ "right", RIGHT },
	{ "up", UP },
	{ "down", DOWN },
	{ "home", HOME },
	{ "end", END },
	{ "select_left", SELECT_LEFT },
	{ "select_right", SELECT_RIGHT },
	{ "select_up", SELECT_UP },
	{ "select_down", SELECT_DOWN },
	{ "select_home", SELECT_HOME },
	{ "select_end", SELECT_END },
	{ "word_left", WORD_LEFT },
	{ "word_right", WORD_RIGHT },
	{ "select_word_left", SELECT_WORD_LEFT },
	{ "select_word_right", SELECT_WORD_RIGHT },
	{ "delete_word_left", DELETE_WORD_LEFT },
	{ "delete_word_right", DELETE_WORD_RIGHT },
	{ "select_all", SELECT_ALL },
	{ "add_caret_above", ADD_CARET_ABOVE },
	{ "add_caret_below", ADD_CARET_BELOW },
	{ "single_caret", SINGLE_CARET },
	{ "newline", NEWLINE },
	{ "tab", TAB },
	{ "backspace", BACKSPACE },
	{ "delete", DELETE },
	{ "copy", COPY },
	{ "cut", CUT },
	{ "paste", PASTE },
	{ "undo", UNDO },
	{ "redo", REDO },
	{ "complete", COMPLETE },
};

<*
 Path to qbed's configuration folder, allocated in `allocator`. Honors `QBED_CONFIG_DIR` when set and non-empty,
 otherwise `<OS config dir>/qbed` (`~/Library/Application Support/qbed` on macOS, `$XDG_CONFIG_HOME/qbed` or
 `~/.config/qbed` on Linux, `%APPDATA%\qbed` on Windows).
*>
fn String? config_dir_path(Allocator allocator) {
	@pool() {
		if (try custom = env::tget_var("QBED_CONFIG_DIR") && custom.len > 0) {
			return custom.copy(allocator);
		}
		path::Path base = env::get_config_dir(tmem)!;
		path::Path full = base.tappend("qbed")!;
		return ((String)full).copy(allocator);
	};
}

<* Path to `file_name` inside `config_dir` (or qbed's default config folder when empty), allocated in `allocator`. *>
fn String? settings_file_path(Allocator allocator, String file_name, String config_dir = "") {
	@pool() {
		String dir = config_dir.len ? config_dir : config_dir_path(tmem)!;
		path::Path base = path::tnew(dir)!;
		path::Path full = base.tappend(file_name)!;
		return ((String)full).copy(allocator);
	};
}

<* Parse a `#RGB`, `#RGBA`, `#RRGGBB` or `#RRGGBBAA` hex color string; fails with BAD_COLOR on invalid input. *>
fn Color? parse_hex_color(String text) {
	String s = text.trim();
	if (!s.len || s[0] != '#') return BAD_COLOR~;
	String hex = s[1..];
	switch (hex.len) {
		case 3:
			char r = hex_digit(hex[0])!;
			char g = hex_digit(hex[1])!;
			char b = hex_digit(hex[2])!;
			return { r * 17, g * 17, b * 17, 255 };
		case 4:
			char r = hex_digit(hex[0])!;
			char g = hex_digit(hex[1])!;
			char b = hex_digit(hex[2])!;
			char a = hex_digit(hex[3])!;
			return { r * 17, g * 17, b * 17, a * 17 };
		case 6:
			return { hex_byte(hex[0], hex[1])!, hex_byte(hex[2], hex[3])!, hex_byte(hex[4], hex[5])!, 255 };
		case 8:
			return {
				hex_byte(hex[0], hex[1])!,
				hex_byte(hex[2], hex[3])!,
				hex_byte(hex[4], hex[5])!,
				hex_byte(hex[6], hex[7])!,
			};
		default: return BAD_COLOR~;
	}
}

<* Format `c` as `#rrggbb` when opaque or `#rrggbbaa` when translucent, allocated in `allocator`. *>
fn String format_hex_color(Allocator allocator, Color c) {
	if (c.a == 255) return string::format(allocator, "#%02x%02x%02x", c.r, c.g, c.b);
	return string::format(allocator, "#%02x%02x%02x%02x", c.r, c.g, c.b, c.a);
}

<* Initialize `self` to qbed's built-in C3 default command chords and no editor overrides. *>
fn void KeymapSettings.init(&self) {
	self.editor_overrides.init(mem);
	self.reset_defaults();
}

<* Reset `self` back to qbed's built-in C3 default chords, freeing any previous overrides. *>
fn void KeymapSettings.reset_defaults(&self) {
	foreach (&s : self.commands) {
		if (s.ptr) s.free(mem);
		*s = { };
	}
	foreach (&b : self.command_overridden) *b = false;
	self.editor_overrides.clear();
	foreach (spec : WORKSPACE_COMMANDS) {
		if (spec.keys.len) self.commands[spec.id.ordinal] = spec.keys.copy(mem);
	}
}

<* Free all heap strings and override entries owned by `self`. *>
fn void KeymapSettings.free(&self) {
	foreach (&s : self.commands) {
		if (s.ptr) s.free(mem);
		*s = { };
	}
	self.editor_overrides.free();
}

<* Initialize `self` with qbed's built-in C3 default themes, syntax palettes and keymap. *>
fn void Settings.init(&self, String config_dir = "") {
	*self = {
		.light_theme = LIGHT_THEME,
		.dark_theme = DARK_THEME,
		.light_syntax = LIGHT_SYNTAX,
		.dark_syntax = DARK_SYNTAX,
		.editor = default_editor_config(),
	};
	self.theme_preset = "default".copy(mem);
	if (config_dir.len) self.config_dir = config_dir.copy(mem);
	self.keymap.init();
	self.default_editor_keys.init(mem);
	kit::Editor sample = kit::editor();
	defer sample.free();
	foreach (b : sample.keymap.bindings) self.default_editor_keys.push(b);
}

<* Free all heap memory owned by `self`. *>
fn void Settings.free(&self) {
	if (self.config_dir.ptr) self.config_dir.free(mem);
	if (self.theme_preset.ptr) self.theme_preset.free(mem);
	self.editor.free();
	self.keymap.free();
	self.default_editor_keys.free();
	*self = { };
}

<* Switch `self` to built-in theme preset `id` and persist it when `themes.json` does not have custom overrides. *>
fn bool Settings.apply_preset(&self, String id) {
	ThemePreset? preset = find_theme_preset(id);
	if (catch preset) return false;
	replace_string(&self.theme_preset, preset.id);
	self.light_theme = preset.light;
	self.dark_theme = preset.dark;
	self.light_syntax = preset.light_syntax;
	self.dark_syntax = preset.dark_syntax;
	if (!self.config_dir.len) return true;
	@pool() {
		String? themes_path = settings_file_path(tmem, THEMES_FILE_NAME, self.config_dir);
		if (catch themes_path) return true;
		if (!file::exists(themes_path) || is_preset_only_themes_file(themes_path)) {
			String parent = directory_of(themes_path);
			if (parent.len) {
				if (try dir = path::tnew(parent)) (void)path::mkdir(dir, recursive: true);
			}
			String json_text = string::tformat("{\n  \"preset\": \"%s\"\n}\n", preset.id);
			if (@ok(file::save(themes_path, json_text))) {
				self.themes_stamp = probe_file_stamp(themes_path);
			}
		}
	};
	return true;
}

<* Return the configured chord string for workspace command `id`, or empty when unbound. *>
fn String Settings.command_keys(&self, CommandId id) => self.keymap.commands[id.ordinal];

<* Return the configured syntax palette matching `t` (dark or light). *>
fn syntax::SyntaxPalette Settings.syntax_palette(&self, Theme* t) => t.dark ? self.dark_syntax : self.light_syntax;

<*
 Apply the loaded keymap overrides in `self` onto `ed`, rebuilding `ed.keymap` from qbui's defaults, workspace edit
 command rebindings and user `"editor"` overrides.
*>
fn void Settings.apply_to_editor(&self, kit::Editor* ed) {
	ed.font_size = self.editor.font_size;
	ed.tab_width = self.editor.tab_width;
	ed.wrap = self.editor.wrap;
	ed.keymap.bindings.clear();
	foreach (b : self.default_editor_keys) ed.keymap.bindings.push(b);

	// Keep editor keymap aligned when the user rebinds or unbinds Edit/Code workspace commands.
	foreach (spec : WORKSPACE_COMMANDS) {
		if (!self.keymap.command_overridden[spec.id.ordinal]) continue;
		String keys = self.keymap.commands[spec.id.ordinal];
		kit::TextAction action;
		if (command_to_editor_action(spec.id, &action)) {
			if (spec.keys.len) {
				if (try old_chord = qbui::chord(spec.keys)) {
					remove_editor_action_chord(&ed.keymap.bindings, old_chord, action);
				}
			}
			if (keys.len) {
				if (try new_chord = qbui::chord(keys)) {
					ed.keymap.bindings.push({ new_chord, action });
				}
			}
		} else if (keys.len) {
			if (try claimed = qbui::chord(keys)) remove_editor_chord(&ed.keymap.bindings, claimed);
		}
	}

	foreach (ov : self.keymap.editor_overrides) {
		if (ov.unbind) {
			remove_editor_chord(&ed.keymap.bindings, ov.chord);
		} else {
			ed.keymap.bindings.push({ ov.chord, ov.action });
		}
	}
}

<*
 Reload `themes.json` and `keymap.json` from `self.config_dir` (resetting missing files or invalid keys to C3 defaults).
 Appends human-readable warning messages (heap-allocated in `mem`) into `warnings` when a file cannot be parsed or has
 invalid entries. Returns true when every present settings file loaded without warnings.
*>
fn bool Settings.reload(&self, List{String}* warnings) {
	replace_string(&self.theme_preset, "default");
	self.light_theme = LIGHT_THEME;
	self.dark_theme = DARK_THEME;
	self.light_syntax = LIGHT_SYNTAX;
	self.dark_syntax = DARK_SYNTAX;
	self.editor.free();
	self.keymap.reset_defaults();
	if (!self.config_dir.len) return true;

	bool ok = true;
	@pool() {
		sz before_settings_warnings = warnings.len();
		String? settings_path = settings_file_path(tmem, SETTINGS_FILE_NAME, self.config_dir);
		if (try settings_path) {
			String data;
			bool exists = read_settings_file(settings_path, SETTINGS_FILE_NAME, &self.settings_stamp, &data, warnings);
			if (exists && !load_settings_json(data, &self.editor, warnings)) {
				ok = false;
			} else if (warnings.len() > before_settings_warnings) {
				ok = false;
			}
		}

		sz before_themes_warnings = warnings.len();
		String? themes_path = settings_file_path(tmem, THEMES_FILE_NAME, self.config_dir);
		if (try themes_path) {
			String data;
			bool exists = read_settings_file(themes_path, THEMES_FILE_NAME, &self.themes_stamp, &data, warnings);
			if (exists && !load_themes_json(
				data,
				&self.light_theme,
				&self.dark_theme,
				&self.light_syntax,
				&self.dark_syntax,
				warnings,
				&self.theme_preset
			)) {
				ok = false;
			} else if (warnings.len() > before_themes_warnings) {
				ok = false;
			}
		}

		sz before_keymap_warnings = warnings.len();
		String? keymap_path = settings_file_path(tmem, KEYMAP_FILE_NAME, self.config_dir);
		if (try keymap_path) {
			String data;
			bool exists = read_settings_file(keymap_path, KEYMAP_FILE_NAME, &self.keymap_stamp, &data, warnings);
			if (exists && !load_keymap_json(data, &self.keymap, warnings)) {
				ok = false;
			} else if (warnings.len() > before_keymap_warnings) {
				ok = false;
			}
		}
	};
	return ok;
}

<* Check whether `settings.json`, `themes.json` or `keymap.json` in `self.config_dir` changed on disk. *>
fn bool Settings.has_disk_changes(&self) {
	if (!self.config_dir.len) return false;
	@pool() {
		if (try sp = settings_file_path(tmem, SETTINGS_FILE_NAME, self.config_dir)) {
			if (!stamps_equal(self.settings_stamp, probe_file_stamp(sp))) return true;
		}
		if (try tp = settings_file_path(tmem, THEMES_FILE_NAME, self.config_dir)) {
			if (!stamps_equal(self.themes_stamp, probe_file_stamp(tp))) return true;
		}
		if (try kp = settings_file_path(tmem, KEYMAP_FILE_NAME, self.config_dir)) {
			if (!stamps_equal(self.keymap_stamp, probe_file_stamp(kp))) return true;
		}
	};
	return false;
}

<*
 Parse `settings.json` content (JSONC) over C3 defaults into `out`. Appends heap-owned warnings to `warnings` and
 returns false when any error or warning occurred.
*>
fn bool load_settings_json(String text, EditorConfig* out, List{String}* warnings) {
	out.free();
	sz start_warnings = warnings.len();
	@pool() {
		Object*? root = json::tparse(text, JSONC);
		if (catch err = root) {
			push_warning(warnings, "%s: invalid JSON (%s)", SETTINGS_FILE_NAME, err);
			return false;
		}
		if (!root.is_map()) {
			push_warning(warnings, "%s: root value must be a JSON object", SETTINGS_FILE_NAME);
			return false;
		}
		root.@each_entry(; String key, Object* val) {
			switch (key) {
				case "font_family":
					if (val.is_string()) {
						replace_string(&out.font_family, val.s.trim());
					} else {
						push_warning(warnings, "%s: \"font_family\" must be a string", SETTINGS_FILE_NAME);
					}
				case "font_size":
					read_settings_float(key, val, &out.font_size, MIN_EDITOR_FONT_SIZE, MAX_EDITOR_FONT_SIZE, warnings);
				case "line_height":
					read_settings_float(key, val, &out.line_height, 1.0f, 3.0f, warnings);
				case "tab_width":
					if (val.is_int() && val.i >= 1 && val.i <= 16) {
						out.tab_width = (sz)val.i;
					} else {
						push_warning(warnings, "%s: \"tab_width\" must be an integer (1..16)", SETTINGS_FILE_NAME);
					}
				case "insert_spaces":
					read_settings_bool(key, val, &out.insert_spaces, warnings);
				case "wrap":
					read_settings_bool(key, val, &out.wrap, warnings);
				case "format_on_save":
					read_settings_bool(key, val, &out.format_on_save, warnings);
				case "max_file_mb":
					if (val.is_int() && val.i >= 1 && val.i <= 100) {
						out.max_file_mb = (long)val.i;
					} else {
						push_warning(warnings, "%s: \"max_file_mb\" must be an integer (1..100)", SETTINGS_FILE_NAME);
					}
				case "show_whitespace":
					if (!val.is_string()) {
						push_warning(
							warnings,
							"%s: \"show_whitespace\" must be \"none\", \"tabs\" or \"all\"",
							SETTINGS_FILE_NAME
						);
					} else if (try mode = WhitespaceMode::lookup_field(key_name, val.s.trim().to_lower_tcopy())) {
						out.show_whitespace = mode;
					} else {
						push_warning(warnings, "%s: unknown show_whitespace \"%s\"", SETTINGS_FILE_NAME, val.s);
					}
				default:
					push_warning(warnings, "%s: unknown key \"%s\"", SETTINGS_FILE_NAME, key);
			}
		};
	};
	return warnings.len() == start_warnings;
}

<* Format `cfg` as a readable `settings.json` template in `allocator`. *>
fn String format_default_settings_json(Allocator allocator, EditorConfig* cfg) {
	DString out;
	out.init(allocator);
	out.append("{\n");
	out.append("  \"font_family\": ");
	append_json_escaped(&out, cfg.font_family);
	out.appendf(",\n  \"font_size\": %.0f,\n", cfg.font_size);
	out.appendf("  \"line_height\": %.2f,\n", cfg.line_height);
	out.appendf("  \"tab_width\": %d,\n", cfg.tab_width);
	out.appendf("  \"insert_spaces\": %s,\n", cfg.insert_spaces ? "true" : "false");
	out.appendf("  \"wrap\": %s,\n", cfg.wrap ? "true" : "false");
	out.appendf("  \"show_whitespace\": \"%s\",\n", cfg.show_whitespace.key_name);
	out.appendf("  \"format_on_save\": %s,\n", cfg.format_on_save ? "true" : "false");
	out.appendf("  \"max_file_mb\": %d\n", cfg.max_file_mb);
	out.append("}\n");
	String copy = out.str_view().copy(allocator);
	out.free();
	return copy;
}

fn void read_settings_float(
	String field,
	Object* val,
	float* out,
	float min_v,
	float max_v,
	List{String}* warnings
) @private {
	double v = 0;
	if (val.is_int()) {
		v = (double)val.i;
	} else if (val.is_float()) {
		v = val.f;
	} else {
		push_warning(warnings, "%s: \"%s\" must be a number", SETTINGS_FILE_NAME, field);
		return;
	}
	if (v < (double)min_v || v > (double)max_v) {
		push_warning(warnings, "%s: \"%s\" out of range (%.0f..%.0f)", SETTINGS_FILE_NAME, field, min_v, max_v);
		return;
	}
	*out = (float)v;
}

fn void read_settings_bool(String field, Object* val, bool* out, List{String}* warnings) @private {
	if (val.is_bool()) {
		*out = val.b;
	} else {
		push_warning(warnings, "%s: \"%s\" must be a boolean", SETTINGS_FILE_NAME, field);
	}
}

<*
 Parse `themes.json` content (JSONC) over the chosen `"preset"` (or built-in C3 defaults) into `light_out`, `dark_out`,
 `light_syntax_out` and `dark_syntax_out`. Appends heap-owned warnings to `warnings` and returns false if any error or
 warning occurred.
*>
fn bool load_themes_json(
	String text,
	Theme* light_out,
	Theme* dark_out,
	syntax::SyntaxPalette* light_syntax_out,
	syntax::SyntaxPalette* dark_syntax_out,
	List{String}* warnings,
	String* preset_out = null
) {
	*light_out = LIGHT_THEME;
	*dark_out = DARK_THEME;
	*light_syntax_out = LIGHT_SYNTAX;
	*dark_syntax_out = DARK_SYNTAX;
	if (preset_out) replace_string(preset_out, "default");

	sz start_warnings = warnings.len();
	@pool() {
		Object*? root = json::tparse(text, JSONC);
		if (catch err = root) {
			push_warning(warnings, "%s: invalid JSON (%s)", THEMES_FILE_NAME, err);
			return false;
		}
		if (!root.is_map()) {
			push_warning(warnings, "%s: root value must be a JSON object", THEMES_FILE_NAME);
			return false;
		}
		if (try pval = root.get("preset")) {
			if (!pval.is_string()) {
				push_warning(warnings, "%s: \"preset\" must be a string", THEMES_FILE_NAME);
			} else if (try preset = find_theme_preset(pval.s.trim())) {
				*light_out = preset.light;
				*dark_out = preset.dark;
				*light_syntax_out = preset.light_syntax;
				*dark_syntax_out = preset.dark_syntax;
				if (preset_out) replace_string(preset_out, preset.id);
			} else {
				push_warning(warnings, "%s: unknown preset \"%s\"", THEMES_FILE_NAME, pval.s);
			}
		}
		root.@each_entry(; String key, Object* val) {
			switch (key) {
				case "preset": break;
				case "light": apply_theme_object("light", val, light_out, light_syntax_out, warnings);
				case "dark": apply_theme_object("dark", val, dark_out, dark_syntax_out, warnings);
				default: push_warning(warnings, "%s: unknown top-level key \"%s\"", THEMES_FILE_NAME, key);
			}
		};
	};
	return warnings.len() == start_warnings;
}

<*
 Parse `keymap.json` content (JSONC) over C3 defaults into `out`. Appends heap-owned warnings to `warnings` and returns
 false if any error or warning occurred.
*>
fn bool load_keymap_json(String text, KeymapSettings* out, List{String}* warnings) {
	out.reset_defaults();
	sz start_warnings = warnings.len();
	@pool() {
		Object*? root = json::tparse(text, JSONC);
		if (catch err = root) {
			push_warning(warnings, "%s: invalid JSON (%s)", KEYMAP_FILE_NAME, err);
			return false;
		}
		if (!root.is_map()) {
			push_warning(warnings, "%s: root value must be a JSON object", KEYMAP_FILE_NAME);
			return false;
		}
		root.@each_entry(; String key, Object* val) {
			switch (key) {
				case "commands":
					apply_commands_keymap(val, out, warnings);
				case "editor":
					apply_editor_keymap_json(val, out, warnings);
				default:
					push_warning(warnings, "%s: unknown top-level key \"%s\"", KEYMAP_FILE_NAME, key);
			}
		};
	};
	return warnings.len() == start_warnings;
}

<* Format `preset`'s light and dark themes and syntax palettes (defaults to built-in Slate) as JSON in `allocator`. *>
fn String format_default_themes_json(Allocator allocator, String preset_id = "default") {
	ThemePreset preset = find_theme_preset(preset_id) ?? THEME_PRESETS[0];
	DString out;
	out.init(allocator);
	out.appendf("{\n  \"preset\": \"%s\",\n", preset.id);
	append_theme_json(&out, "light", &preset.light, &preset.light_syntax, true);
	append_theme_json(&out, "dark", &preset.dark, &preset.dark_syntax, false);
	out.append("}\n");
	String copy = out.str_view().copy(allocator);
	out.free();
	return copy;
}

<* Format qbed's built-in command keymap and empty editor override map as a readable JSON file in `allocator`. *>
fn String format_default_keymap_json(Allocator allocator) {
	DString out;
	out.init(allocator);
	out.append("{\n  \"commands\": {\n");
	foreach (i, spec : WORKSPACE_COMMANDS) {
		out.appendf("    \"%s\": \"%s\"%s\n", spec.id.key_name, spec.keys, i + 1 < WORKSPACE_COMMANDS.len ? "," : "");
	}
	out.append("  },\n  \"editor\": {}\n}\n");
	String copy = out.str_view().copy(allocator);
	out.free();
	return copy;
}

<*
 Ensure `<config_dir>/<file_name>` exists on disk, writing `default_contents` (and creating parent directories) when
 missing. Returns the file path in `allocator` on success.
*>
fn String? ensure_settings_file(Allocator allocator, String config_dir, String file_name, String default_contents) {
	String full = settings_file_path(allocator, file_name, config_dir)!;
	if (!file::exists(full)) {
		@pool() {
			String parent = directory_of(full);
			if (parent.len) {
				if (try dir = path::tnew(parent)) (void)path::mkdir(dir, recursive: true);
			}
		};
		if (catch err = file::save(full, default_contents)) {
			full.free(allocator);
			return err~;
		}
	}
	return full;
}

<* Free all heap warning strings inside `warnings` and clear the list. *>
fn void free_warnings(List{String}* warnings) {
	foreach (w : *warnings) {
		if (w.ptr) w.free(mem);
	}
	warnings.clear();
}

fn bool is_preset_only_themes_file(String file_path) @private {
	char[]? raw = file::load_temp(file_path);
	if (catch raw) return false;
	Object*? root = json::tparse((String)raw, JSONC);
	if (catch root) return false;
	if (!root.is_map()) return false;
	return !root.has_key("light") && !root.has_key("dark");
}

fn char? hex_digit(char c) @private {
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return BAD_COLOR~;
}

fn char? hex_byte(char hi, char lo) @private => (hex_digit(hi)! << 4) | hex_digit(lo)!;

macro void push_warning(List{String}* warnings, String $fmt, ...) @private {
	warnings.push(string::format(mem, $fmt, ...$vaarg));
}

fn void apply_theme_object(
	String section,
	Object* obj,
	Theme* theme,
	syntax::SyntaxPalette* syn,
	List{String}* warnings
) @private {
	if (!obj.is_map()) {
		push_warning(warnings, "%s: \"%s\" must be a JSON object", THEMES_FILE_NAME, section);
		return;
	}
	obj.@each_entry(; String key, Object* val) {
		switch (key) {
			case "background": read_color(section, key, val, &theme.background, warnings);
			case "surface": read_color(section, key, val, &theme.surface, warnings);
			case "popover": read_color(section, key, val, &theme.popover, warnings);
			case "text": read_color(section, key, val, &theme.text, warnings);
			case "muted": read_color(section, key, val, &theme.muted, warnings);
			case "primary": read_color(section, key, val, &theme.primary, warnings);
			case "on_primary": read_color(section, key, val, &theme.on_primary, warnings);
			case "border": read_color(section, key, val, &theme.border, warnings);
			case "hover": read_color(section, key, val, &theme.hover, warnings);
			case "selection": read_color(section, key, val, &theme.selection, warnings);
			case "focus": read_color(section, key, val, &theme.focus, warnings);
			case "danger": read_color(section, key, val, &theme.danger, warnings);
			case "on_danger": read_color(section, key, val, &theme.on_danger, warnings);
			case "warning": read_color(section, key, val, &theme.warning, warnings);
			case "success": read_color(section, key, val, &theme.success, warnings);
			case "shadow": apply_shadow_object(section, val, &theme.shadow, warnings);
			case "space": read_float(section, key, val, &theme.space, 1, 64, warnings);
			case "radius": apply_scale_object(section, "radius", val, &theme.radius, 0, 64, warnings);
			case "font_size": apply_scale_object(section, "font_size", val, &theme.font_size, 6, 72, warnings);
			case "dark":
				if (val.is_bool()) {
					theme.dark = val.b;
				} else {
					push_warning(warnings, "%s: %s.dark must be a boolean", THEMES_FILE_NAME, section);
				}
			case "syntax": apply_syntax_object(section, val, syn, warnings);
			default:
				push_warning(warnings, "%s: unknown key \"%s.%s\"", THEMES_FILE_NAME, section, key);
		}
	};
}

fn void apply_shadow_object(String section, Object* obj, Shadow* shadow, List{String}* warnings) @private {
	if (!obj.is_map()) {
		push_warning(warnings, "%s: %s.shadow must be a JSON object", THEMES_FILE_NAME, section);
		return;
	}
	obj.@each_entry(; String key, Object* val) {
		switch (key) {
			case "x": read_float(section, "shadow.x", val, &shadow.x, -128, 128, warnings);
			case "y": read_float(section, "shadow.y", val, &shadow.y, -128, 128, warnings);
			case "blur": read_float(section, "shadow.blur", val, &shadow.blur, 0, 128, warnings);
			case "color": read_color(section, "shadow.color", val, &shadow.color, warnings);
			default:
				push_warning(warnings, "%s: unknown key \"%s.shadow.%s\"", THEMES_FILE_NAME, section, key);
		}
	};
}

fn void apply_scale_object(
	String section,
	String field,
	Object* obj,
	Scale* scale,
	float min_v,
	float max_v,
	List{String}* warnings
) @private {
	if (!obj.is_map()) {
		push_warning(warnings, "%s: %s.%s must be a JSON object", THEMES_FILE_NAME, section, field);
		return;
	}
	obj.@each_entry(; String key, Object* val) {
		String label = string::tformat("%s.%s", field, key);
		switch (key) {
			case "sm": read_float(section, label, val, &scale.sm, min_v, max_v, warnings);
			case "md": read_float(section, label, val, &scale.md, min_v, max_v, warnings);
			case "lg": read_float(section, label, val, &scale.lg, min_v, max_v, warnings);
			default:
				push_warning(warnings, "%s: unknown key \"%s.%s\"", THEMES_FILE_NAME, section, label);
		}
	};
}

fn void apply_syntax_object(String section, Object* obj, syntax::SyntaxPalette* syn, List{String}* warnings) @private {
	if (!obj.is_map()) {
		push_warning(warnings, "%s: %s.syntax must be a JSON object", THEMES_FILE_NAME, section);
		return;
	}
	String prefix = string::tformat("%s.syntax", section);
	obj.@each_entry(; String key, Object* val) {
		switch (key) {
			case "comment": read_color(prefix, key, val, &syn.comment, warnings);
			case "doc_comment": read_color(prefix, key, val, &syn.doc_comment, warnings);
			case "keyword": read_color(prefix, key, val, &syn.keyword, warnings);
			case "type": read_color(prefix, key, val, &syn.type, warnings);
			case "function": read_color(prefix, key, val, &syn.function, warnings);
			case "string": read_color(prefix, key, val, &syn.string, warnings);
			case "escape": read_color(prefix, key, val, &syn.escape, warnings);
			case "number": read_color(prefix, key, val, &syn.number, warnings);
			case "constant": read_color(prefix, key, val, &syn.constant, warnings);
			case "attribute": read_color(prefix, key, val, &syn.attribute, warnings);
			case "property": read_color(prefix, key, val, &syn.property, warnings);
			case "module_name": read_color(prefix, key, val, &syn.module_name, warnings);
			case "operator": read_color(prefix, key, val, &syn.operator, warnings);
			case "punctuation": read_color(prefix, key, val, &syn.punctuation, warnings);
			case "heading": read_color(prefix, key, val, &syn.heading, warnings);
			case "emphasis": read_color(prefix, key, val, &syn.emphasis, warnings);
			case "strong": read_color(prefix, key, val, &syn.strong, warnings);
			case "link": read_color(prefix, key, val, &syn.link, warnings);
			default:
				push_warning(warnings, "%s: unknown key \"%s.%s\"", THEMES_FILE_NAME, prefix, key);
		}
	};
}

fn void read_color(String section, String field, Object* val, Color* out, List{String}* warnings) @private {
	if (!val.is_string()) {
		push_warning(warnings, "%s: %s.%s must be a hex color string", THEMES_FILE_NAME, section, field);
		return;
	}
	Color? parsed = parse_hex_color(val.s);
	if (catch parsed) {
		push_warning(warnings, "%s: invalid color \"%s\" for %s.%s", THEMES_FILE_NAME, val.s, section, field);
		return;
	}
	*out = parsed;
}

fn void read_float(
	String section,
	String field,
	Object* val,
	float* out,
	float min_v,
	float max_v,
	List{String}* warnings
) @private {
	double v = 0;
	if (val.is_int()) {
		v = (double)val.i;
	} else if (val.is_float()) {
		v = val.f;
	} else {
		push_warning(warnings, "%s: %s.%s must be a number", THEMES_FILE_NAME, section, field);
		return;
	}
	if (v < (double)min_v || v > (double)max_v) {
		push_warning(warnings, "%s: %s.%s out of range (%.0f..%.0f)", THEMES_FILE_NAME, section, field, min_v, max_v);
		return;
	}
	*out = (float)v;
}

fn void apply_commands_keymap(Object* obj, KeymapSettings* out, List{String}* warnings) @private {
	if (!obj.is_map()) {
		push_warning(warnings, "%s: \"commands\" must be a JSON object", KEYMAP_FILE_NAME);
		return;
	}
	obj.@each_entry(; String key, Object* val) {
		apply_one_command_keymap(key, val, out, warnings);
	};
}

fn void apply_one_command_keymap(String key, Object* val, KeymapSettings* out, List{String}* warnings) @private {
	CommandId? cmd = CommandId::lookup_field(key_name, key);
	if (catch cmd) {
		push_warning(warnings, "%s: unknown command \"%s\"", KEYMAP_FILE_NAME, key);
		return;
	}
	if (val.is_null()) {
		replace_string(&out.commands[cmd.ordinal], "");
		out.command_overridden[cmd.ordinal] = true;
		return;
	}
	if (!val.is_string()) {
		push_warning(warnings, "%s: commands.%s must be a chord string or null", KEYMAP_FILE_NAME, key);
		return;
	}
	String chord_text = val.s.trim();
	if (!chord_text.len) {
		replace_string(&out.commands[cmd.ordinal], "");
		out.command_overridden[cmd.ordinal] = true;
		return;
	}
	if (catch qbui::chord(chord_text)) {
		push_warning(warnings, "%s: invalid chord \"%s\" for commands.%s", KEYMAP_FILE_NAME, chord_text, key);
		return;
	}
	replace_string(&out.commands[cmd.ordinal], chord_text);
	out.command_overridden[cmd.ordinal] = true;
}

fn void apply_editor_keymap_json(Object* obj, KeymapSettings* out, List{String}* warnings) @private {
	if (!obj.is_map()) {
		push_warning(warnings, "%s: \"editor\" must be a JSON object", KEYMAP_FILE_NAME);
		return;
	}
	obj.@each_entry(; String key, Object* val) {
		apply_one_editor_keymap(key, val, out, warnings);
	};
}

fn void apply_one_editor_keymap(String key, Object* val, KeymapSettings* out, List{String}* warnings) @private {
	Chord? parsed = qbui::chord(key.trim());
	if (catch parsed) {
		push_warning(warnings, "%s: invalid editor chord \"%s\"", KEYMAP_FILE_NAME, key);
		return;
	}
	if (val.is_null()) {
		out.editor_overrides.push({ .chord = parsed, .unbind = true });
		return;
	}
	if (!val.is_string()) {
		push_warning(warnings, "%s: editor.\"%s\" must be an action name or null", KEYMAP_FILE_NAME, key);
		return;
	}
	String name = val.s.trim();
	if (!name.len) {
		out.editor_overrides.push({ .chord = parsed, .unbind = true });
		return;
	}
	kit::TextAction action;
	if (!find_editor_action(name, &action)) {
		push_warning(warnings, "%s: unknown editor action \"%s\" for \"%s\"", KEYMAP_FILE_NAME, name, key);
		return;
	}
	out.editor_overrides.push({ .chord = parsed, .unbind = false, .action = action });
}

fn bool find_editor_action(String name, kit::TextAction* out) @private {
	foreach (entry : EDITOR_ACTION_NAMES) {
		if (entry.name.compare_to_ignore_case(name) == 0) {
			*out = entry.action;
			return true;
		}
	}
	return false;
}

fn bool command_to_editor_action(CommandId id, kit::TextAction* out) @private {
	switch (id) {
		case UNDO: *out = UNDO; return true;
		case REDO: *out = REDO; return true;
		case CUT: *out = CUT; return true;
		case COPY: *out = COPY; return true;
		case PASTE: *out = PASTE; return true;
		case SELECT_ALL: *out = SELECT_ALL; return true;
		case TRIGGER_COMPLETION: *out = COMPLETE; return true;
		default: return false;
	}
}

fn bool chords_equal(Chord a, Chord b) @private {
	return a.key == b.key && a.mods.shift == b.mods.shift && a.mods.ctrl == b.mods.ctrl && a.mods.alt == b.mods.alt
		&& a.mods.cmd == b.mods.cmd;
}

fn void remove_editor_chord(List{keymap::Binding{kit::TextAction}}* list, Chord target) @private {
	for (sz i = list.len() - 1; i >= 0; i--) {
		if (chords_equal((*list)[i].chord, target)) list.remove_at(i);
	}
}

fn void remove_editor_action_chord(
	List{keymap::Binding{kit::TextAction}}* list,
	Chord target,
	kit::TextAction action
) @private {
	for (sz i = list.len() - 1; i >= 0; i--) {
		if ((*list)[i].action == action && chords_equal((*list)[i].chord, target)) list.remove_at(i);
	}
}

fn ulong hash_settings_bytes(char[] data) @private {
	ulong h = 14695981039346656037ul;
	foreach (b : data) h = (h ^ (ulong)b) * 1099511628211ul;
	return h;
}

fn bool stamps_equal(FileStamp a, FileStamp b) @private {
	return a.exists == b.exists && a.size == b.size && a.mtime == b.mtime && a.hash == b.hash;
}

fn FileStamp probe_file_stamp(String file_path) @private {
	if (!file::exists(file_path)) return { };
	long? size = file::get_size(file_path);
	if (catch size) return { .exists = true };
	Time mtime = file::last_modified(file_path) ?? (Time)0;
	ulong hash = 0;
	if (size >= 0 && size <= MAX_SETTINGS_FILE_BYTES) {
		if (try data = file::load_temp(file_path)) hash = hash_settings_bytes(data);
	}
	return { .exists = true, .size = size, .mtime = mtime, .hash = hash };
}

fn bool read_settings_file(
	String file_path,
	String display_name,
	FileStamp* stamp_out,
	String* data_out,
	List{String}* warnings
) @private {
	*stamp_out = { };
	*data_out = "";
	if (!file::exists(file_path)) return false;
	long? size = file::get_size(file_path);
	if (catch err = size) {
		*stamp_out = { .exists = true };
		push_warning(warnings, "%s: cannot inspect file (%s)", display_name, err);
		return false;
	}
	Time mtime = file::last_modified(file_path) ?? (Time)0;
	if (size > MAX_SETTINGS_FILE_BYTES) {
		*stamp_out = { .exists = true, .size = size, .mtime = mtime };
		push_warning(warnings, "%s: file is too large (%d bytes)", display_name, size);
		return false;
	}
	char[]? raw = file::load_temp(file_path);
	if (catch err = raw) {
		*stamp_out = { .exists = true, .size = size, .mtime = mtime };
		push_warning(warnings, "%s: cannot read file (%s)", display_name, err);
		return false;
	}
	*stamp_out = { .exists = true, .size = size, .mtime = mtime, .hash = hash_settings_bytes(raw) };
	*data_out = (String)raw;
	return true;
}

fn void append_theme_json(DString* out, String name, Theme* t, syntax::SyntaxPalette* s, bool trailing_comma) @private {
	@pool() {
		out.appendf("  \"%s\": {\n", name);
		append_color_field(out, "    ", "background", t.background, true);
		append_color_field(out, "    ", "surface", t.surface, true);
		append_color_field(out, "    ", "popover", t.popover, true);
		append_color_field(out, "    ", "text", t.text, true);
		append_color_field(out, "    ", "muted", t.muted, true);
		append_color_field(out, "    ", "primary", t.primary, true);
		append_color_field(out, "    ", "on_primary", t.on_primary, true);
		append_color_field(out, "    ", "border", t.border, true);
		append_color_field(out, "    ", "hover", t.hover, true);
		append_color_field(out, "    ", "selection", t.selection, true);
		append_color_field(out, "    ", "focus", t.focus, true);
		append_color_field(out, "    ", "danger", t.danger, true);
		append_color_field(out, "    ", "on_danger", t.on_danger, true);
		append_color_field(out, "    ", "warning", t.warning, true);
		append_color_field(out, "    ", "success", t.success, true);
		out.appendf(
			"    \"shadow\": { \"x\": %.0f, \"y\": %.0f, \"blur\": %.0f, \"color\": \"%s\" },\n",
			t.shadow.x,
			t.shadow.y,
			t.shadow.blur,
			format_hex_color(tmem, t.shadow.color)
		);
		out.appendf("    \"space\": %.0f,\n", t.space);
		out.appendf(
			"    \"radius\": { \"sm\": %.0f, \"md\": %.0f, \"lg\": %.0f },\n",
			t.radius.sm,
			t.radius.md,
			t.radius.lg
		);
		out.appendf(
			"    \"font_size\": { \"sm\": %.0f, \"md\": %.0f, \"lg\": %.0f },\n",
			t.font_size.sm,
			t.font_size.md,
			t.font_size.lg
		);
		out.appendf("    \"dark\": %s,\n", t.dark ? "true" : "false");
		out.append("    \"syntax\": {\n");
		append_color_field(out, "      ", "comment", s.comment, true);
		append_color_field(out, "      ", "doc_comment", s.doc_comment, true);
		append_color_field(out, "      ", "keyword", s.keyword, true);
		append_color_field(out, "      ", "type", s.type, true);
		append_color_field(out, "      ", "function", s.function, true);
		append_color_field(out, "      ", "string", s.string, true);
		append_color_field(out, "      ", "escape", s.escape, true);
		append_color_field(out, "      ", "number", s.number, true);
		append_color_field(out, "      ", "constant", s.constant, true);
		append_color_field(out, "      ", "attribute", s.attribute, true);
		append_color_field(out, "      ", "property", s.property, true);
		append_color_field(out, "      ", "module_name", s.module_name, true);
		append_color_field(out, "      ", "operator", s.operator, true);
		append_color_field(out, "      ", "punctuation", s.punctuation, true);
		append_color_field(out, "      ", "heading", s.heading, true);
		append_color_field(out, "      ", "emphasis", s.emphasis, true);
		append_color_field(out, "      ", "strong", s.strong, true);
		append_color_field(out, "      ", "link", s.link, false);
		out.append("    }\n");
		out.appendf("  }%s\n", trailing_comma ? "," : "");
	};
}

fn void append_color_field(DString* out, String indent, String name, Color c, bool comma) @private {
	out.appendf("%s\"%s\": \"%s\"%s\n", indent, name, format_hex_color(tmem, c), comma ? "," : "");
}
