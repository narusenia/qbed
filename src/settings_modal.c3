// Interactive Settings modal (Cmd/Ctrl+,): Appearance controls, live theme swatches, Keymap overview and config files.
module qbed;
import qbed::syntax, qbui, qbui::kit, qbui::kit::headless, std::io::file;

const String[*] SETTINGS_TABS @private = { "Appearance", "Keymap", "Files" };

<* Open or toggle the Settings modal dialog. *>
fn void Workspace.open_settings(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	self.settings_open = !self.settings_open;
	if (!self.settings_open) restore_editor_focus(self, cx);
}

<* Close the Settings modal dialog and return focus to the active editor. *>
fn void Workspace.close_settings(&self, Cx* cx) {
	if (!self.settings_open) return;
	self.settings_open = false;
	restore_editor_focus(self, cx);
}

<* Switch the active tab inside the Settings modal. *>
fn void Workspace.select_settings_tab(&self, Cx* cx, usz index) {
	if (index >= SETTINGS_TABS.len) return;
	self.settings_tab = index;
}

<* Open `file_name` from the Settings modal and close the modal so the file can be edited right away. *>
fn void Workspace.open_settings_file_from_modal(&self, Cx* cx, String file_name) {
	self.settings_open = false;
	self.open_settings_file(cx, file_name);
}

<* Switch to built-in theme preset at `index` in `THEME_PRESETS` and apply it live. *>
fn void Workspace.select_theme_preset(&self, Cx* cx, usz index) {
	if (index >= THEME_PRESETS.len || !self.settings) return;
	ThemePreset preset = THEME_PRESETS[index];
	if (!self.settings.apply_preset(preset.id)) return;
	apply_loaded_themes(self, cx);
	foreach (&tab : self.tabs) (void)tab.editor.notify(cx);
	@pool() {
		String label = string::tformat("Theme: %s", preset.label);
		self.set_status(label);
		self.toaster.show(cx, { .title = label, .kind = INFO, .duration = qbui::ms(2000) });
	};
}

fn void render_settings_modal(Workspace* self, Cx* cx, Theme* t) @private {
	Style card = {
		.flex = COLUMN,
		.w = 640,
		.max_h = 610,
		.bg = t.popover,
		.border = 1,
		.border_color = t.border,
		.rounded = t.radius.lg,
		.shadow = t.shadow,
		.clip = true,
	};
	headless::@modal(
		cx,
		cx.handler(&Workspace.close_settings),
		{ .flex = COLUMN, .align = CENTER, .justify = CENTER, .bg = { 0, 0, 0, 110 } }
	) {
		cx.@div(card) {
			render_settings_header(self, cx, t);
			cx.box({ .h = 1, .bg = t.border });
			cx.@div({ .flex = COLUMN, .grow = 1, .min_h = 380, .max_h = 480, .bg = t.background }) {
				switch (self.settings_tab) {
					case 0: render_settings_appearance_tab(self, cx, t);
					case 1: render_settings_keymap_tab(self, cx, t);
					default: render_settings_files_tab(self, cx, t);
				}
			};
			cx.box({ .h = 1, .bg = t.border });
			render_settings_footer(self, cx, t);
		};
	};
}

fn void render_settings_header(Workspace* self, Cx* cx, Theme* t) @private {
	cx.@div(
		{
			.flex = ROW,
			.align = CENTER,
			.justify = SPACE_BETWEEN,
			.px = t.space * 4,
			.pt = t.space * 3,
			.pb = t.space * 2,
			.bg = t.surface,
		}
	) {
		cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2 }) {
			cx.icon(Lucide.SETTINGS, { .w = 15, .color = t.primary });
			cx.text("Settings", { .color = t.text, .font_size = t.font_size.lg });
		};
		render_inline_icon_btn(cx, t, qbui::icon(Lucide.X), "Close", cx.on_click(&Workspace.close_settings));
	};
	cx.@div({ .flex = ROW, .px = t.space * 4, .bg = t.surface }) {
		kit::@tabs(cx, &SETTINGS_TABS, self.settings_tab, &Workspace.select_settings_tab);
	};
}

fn void render_settings_appearance_tab(Workspace* self, Cx* cx, Theme* t) @private {
	Style scroll_box = {
		.flex = COLUMN,
		.grow = 1,
		.gap = t.space * 4,
		.p = t.space * 4,
		.scroll = &self.settings_scroll,
		.scroll_bar = { .width = 4, .color = t.muted.alpha(56), .mode = AUTO_HIDE },
	};
	cx.@div(scroll_box) {
		cx.@div({ .flex = ROW, .align = CENTER, .justify = SPACE_BETWEEN, .gap = t.space * 3 }) {
			cx.@div({ .flex = COLUMN, .gap = t.space / 2 }) {
				cx.text("Theme Mode", { .color = t.text });
				cx.text(
					"Follow the OS appearance or lock qbed to light or dark.",
					{ .color = t.muted, .font_size = t.font_size.sm }
				);
			};
			cx.@div({ .flex = ROW, .gap = t.space }) {
				render_mode_pill(
					cx,
					t,
					"System",
					self.follows_system_theme,
					cx.on_click(&Workspace.follow_system_theme)
				);
				render_mode_pill(
					cx,
					t,
					"Dark",
					!self.follows_system_theme && t.dark,
					cx.on_click(&Workspace.use_dark_theme)
				);
				render_mode_pill(
					cx,
					t,
					"Light",
					!self.follows_system_theme && !t.dark,
					cx.on_click(&Workspace.use_light_theme)
				);
			};
		};

		cx.@div({ .flex = COLUMN, .gap = t.space * 2 }) {
			cx.text("Theme Preset", { .color = t.text });
			cx.@div({ .flex = ROW, .wrap = true, .gap = t.space * 2 }) {
				foreach (usz i, preset : THEME_PRESETS) {
					bool active = self.settings && self.settings.theme_preset == preset.id;
					Theme preview = t.dark ? preset.dark : preset.light;
					syntax::SyntaxPalette psyn = t.dark ? preset.dark_syntax : preset.light_syntax;
					render_preset_card(
						cx,
						t,
						preset.label,
						active,
						preview.background,
						preview.primary,
						psyn.keyword,
						i
					);
				}
			};
		};

		cx.@div({ .flex = ROW, .align = CENTER, .justify = SPACE_BETWEEN, .gap = t.space * 3 }) {
			cx.@div({ .flex = COLUMN, .gap = t.space / 2 }) {
				cx.text("Wrap Lines", { .color = t.text });
				cx.text("Wrap long code lines to the editor width.", { .color = t.muted, .font_size = t.font_size.sm });
			};
			kit::toggle_switch(cx, "", self.wrap, cx.on_click(&Workspace.toggle_wrap));
		};

		cx.box({ .h = 1, .bg = t.border });

		cx.@div({ .flex = COLUMN, .gap = t.space * 2 }) {
			cx.text(
				t.dark ? "Active Dark Theme Swatches" : "Active Light Theme Swatches",
				{ .color = t.text, .font_size = t.font_size.sm }
			);
			cx.@div({ .flex = ROW, .wrap = true, .gap = t.space * 2 }) {
				render_color_swatch(cx, t, "background", t.background);
				render_color_swatch(cx, t, "surface", t.surface);
				render_color_swatch(cx, t, "popover", t.popover);
				render_color_swatch(cx, t, "primary", t.primary);
				render_color_swatch(cx, t, "text", t.text);
				render_color_swatch(cx, t, "muted", t.muted);
				render_color_swatch(cx, t, "border", t.border);
				render_color_swatch(cx, t, "danger", t.danger);
				render_color_swatch(cx, t, "warning", t.warning);
				render_color_swatch(cx, t, "success", t.success);
			};
		};

		syntax::SyntaxPalette syn = self.settings.syntax_palette(t);
		cx.@div({ .flex = COLUMN, .gap = t.space * 2 }) {
			cx.text("Syntax Palette", { .color = t.text, .font_size = t.font_size.sm });
			cx.@div({ .flex = ROW, .wrap = true, .gap = t.space * 2 }) {
				render_color_swatch(cx, t, "keyword", syn.keyword);
				render_color_swatch(cx, t, "type", syn.type);
				render_color_swatch(cx, t, "function", syn.function);
				render_color_swatch(cx, t, "string", syn.string);
				render_color_swatch(cx, t, "number", syn.number);
				render_color_swatch(cx, t, "comment", syn.comment);
			};
		};
	};
}

fn void render_settings_keymap_tab(Workspace* self, Cx* cx, Theme* t) @private {
	Style scroll_box = {
		.flex = COLUMN,
		.grow = 1,
		.py = t.space * 2,
		.scroll = &self.settings_keymap_scroll,
		.scroll_bar = { .width = 4, .color = t.muted.alpha(56), .mode = AUTO_HIDE },
	};
	cx.@div(scroll_box) {
		foreach (spec : WORKSPACE_COMMANDS) {
			String chord = self.settings.command_keys(spec.id);
			cx.@div(
				{
					.flex = ROW,
					.align = CENTER,
					.gap = t.space * 2,
					.px = t.space * 4,
					.py = t.space * 1.25f,
					.hover = { .bg = t.hover },
				}
			) {
				Icon icon = command_icon(spec.id);
				if (!icon.is_empty()) {
					cx.icon(icon, { .w = 12, .color = t.muted });
				} else {
					cx.box({ .w = 12 });
				}
				cx.text(spec.palette_label, { .color = t.text, .font_size = t.font_size.sm + 1, .grow = 1 });
				cx.text(spec.id.key_name, { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
				cx.@div(
					{
						.min_w = 88,
						.px = t.space * 1.5f,
						.py = t.space / 2,
						.justify = END,
						.flex = ROW,
						.rounded = t.radius.sm,
						.bg = chord.len ? t.surface : { },
					}
				) {
					cx.text(
						chord.len ? kit::format_chord(chord, tmem) : "—",
						{ .color = chord.len ? t.text : t.muted, .font_size = t.font_size.sm, .nowrap = true }
					);
				};
			};
		}
	};
}

fn void render_settings_files_tab(Workspace* self, Cx* cx, Theme* t) @private {
	String dir = self.settings.config_dir;
	if (!dir.len) dir = config_dir_path(tmem) ?? "(unavailable)";
	cx.@div({ .flex = COLUMN, .grow = 1, .gap = t.space * 3, .p = t.space * 4 }) {
		cx.@div({ .flex = COLUMN, .gap = t.space }) {
			cx.text("Configuration Folder", { .color = t.text });
			cx.text(
				dir,
				{
					.font = self.font,
					.color = t.muted,
					.font_size = t.font_size.sm,
					.p = t.space * 2,
					.bg = t.surface,
					.border = 1,
					.border_color = t.border,
					.rounded = t.radius.sm,
				}
			);
		};
		render_settings_file_row(
			self,
			cx,
			t,
			THEMES_FILE_NAME,
			"Light & dark UI themes and syntax colors (JSONC)",
			dir
		);
		render_settings_file_row(
			self,
			cx,
			t,
			KEYMAP_FILE_NAME,
			"Workspace command and editor key bindings (JSONC)",
			dir
		);
		cx.text(
			"Edits reload automatically when saved in qbed or changed on disk. Missing files or keys fall back to built-in defaults.",
			{ .color = t.muted, .font_size = t.font_size.sm }
		);
	};
}

fn void render_settings_file_row(
	Workspace* self,
	Cx* cx,
	Theme* t,
	String file_name,
	String desc,
	String dir
) @private {
	String full = settings_file_path(tmem, file_name, dir) ?? "";
	bool present = full.len && file::exists(full);
	cx.@div(
		{
			.flex = ROW,
			.align = CENTER,
			.justify = SPACE_BETWEEN,
			.gap = t.space * 3,
			.p = t.space * 2.5f,
			.bg = t.surface,
			.border = 1,
			.border_color = t.border,
			.rounded = t.radius.md,
		}
	) {
		cx.@div({ .flex = COLUMN, .gap = t.space / 2, .grow = 1 }) {
			cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2 }) {
				cx.text(file_name, { .font = self.font, .color = t.text, .font_size = t.font_size.sm + 1 });
				cx.text(
					present ? "Custom" : "Using defaults",
					{ .color = present ? t.success : t.muted, .font_size = t.font_size.sm }
				);
			};
			cx.text(desc, { .color = t.muted, .font_size = t.font_size.sm });
		};
		kit::button(
			cx,
			present ? "Edit" : "Create & Edit",
			cx.on_click(&Workspace.open_settings_file_from_modal, file_name),
			GHOST
		);
	};
}

fn void render_settings_footer(Workspace* self, Cx* cx, Theme* t) @private {
	cx.@div(
		{
			.flex = ROW,
			.align = CENTER,
			.justify = SPACE_BETWEEN,
			.px = t.space * 4,
			.py = t.space * 2.5f,
			.bg = t.surface,
		}
	) {
		cx.@div({ .flex = ROW, .gap = t.space * 2 }) {
			kit::button(
				cx,
				"Open themes.json",
				cx.on_click(&Workspace.open_settings_file_from_modal, THEMES_FILE_NAME),
				GHOST,
				icon: qbui::icon(Lucide.FILE_BRACES)
			);
			kit::button(
				cx,
				"Open keymap.json",
				cx.on_click(&Workspace.open_settings_file_from_modal, KEYMAP_FILE_NAME),
				GHOST,
				icon: qbui::icon(Lucide.KEY)
			);
		};
		cx.@div({ .flex = ROW, .gap = t.space * 2 }) {
			kit::button(
				cx,
				"Reload",
				cx.on_click(&Workspace.run_command, CommandId.RELOAD_SETTINGS),
				GHOST,
				icon: qbui::icon(Lucide.REFRESH_CW)
			);
			kit::button(cx, "Done", cx.on_click(&Workspace.close_settings), PRIMARY);
		};
	};
}

fn void render_preset_card(
	Cx* cx,
	Theme* t,
	String label,
	bool active,
	Color bg,
	Color accent,
	Color keyword,
	usz index
) @private {
	Style style = {
		.flex = ROW,
		.align = CENTER,
		.gap = t.space * 1.5f,
		.px = t.space * 2.5f,
		.py = t.space * 1.5f,
		.rounded = t.radius.md,
		.bg = active ? t.selection : t.surface,
		.border = 1,
		.border_color = active ? t.primary : t.border,
		.hover = { .bg = active ? t.selection : t.hover },
		.cursor = POINTER,
	};
	headless::@button(cx, style, cx.on_click(&Workspace.select_theme_preset, index)) {
		cx.@div({ .flex = ROW, .align = CENTER, .gap = 3 }) {
			cx.box({ .w = 10, .h = 10, .rounded = 5, .bg = bg, .border = 1, .border_color = t.border });
			cx.box({ .w = 10, .h = 10, .rounded = 5, .bg = accent });
			cx.box({ .w = 10, .h = 10, .rounded = 5, .bg = keyword });
		};
		cx.text(label, { .color = t.text, .font_size = t.font_size.sm, .nowrap = true });
	};
}

fn void render_mode_pill(Cx* cx, Theme* t, String label, bool active, On on) @private {
	Style style = {
		.px = t.space * 2.5f,
		.py = t.space,
		.rounded = t.radius.sm,
		.bg = active ? t.primary : t.surface,
		.border = 1,
		.border_color = active ? t.primary : t.border,
		.hover = { .bg = active ? t.primary : t.hover },
		.cursor = POINTER,
	};
	headless::@button(cx, style, on) {
		cx.text(label, { .color = active ? t.on_primary : t.text, .font_size = t.font_size.sm, .nowrap = true });
	};
}

fn void render_color_swatch(Cx* cx, Theme* t, String label, Color c) @private {
	cx.@div(
		{
			.flex = ROW,
			.align = CENTER,
			.gap = t.space * 1.5f,
			.px = t.space * 2,
			.py = t.space,
			.bg = t.surface,
			.border = 1,
			.border_color = t.border,
			.rounded = t.radius.sm,
		}
	) {
		cx.box({ .w = 12, .h = 12, .rounded = 2, .bg = c, .border = 1, .border_color = t.border });
		cx.text(label, { .color = t.text, .font_size = t.font_size.sm, .nowrap = true });
		cx.text(format_hex_color(tmem, c), { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
	};
}
