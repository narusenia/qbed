// qbed's quiet Zed-like light and dark themes, and the look of its code editor.
module qbed;
import qbui, qbui::kit, qbui::kit::headless;

<* Code font size in logical pixels. *>
const float EDITOR_FONT_SIZE = 13;

<* Distance between code lines as a multiple of the font size. *>
const float EDITOR_LINE_HEIGHT = 1.5f;

<* Quiet alabaster light theme: dense spacing, thin borders and a single slate-blue accent. *>
const Theme LIGHT_THEME = {
	.background = { 0xfa, 0xfa, 0xfa, 255 },
	.surface = { 0xf1, 0xf2, 0xf4, 255 },
	.popover = { 0xff, 0xff, 0xff, 255 },
	.text = { 0x24, 0x27, 0x2e, 255 },
	.muted = { 0x83, 0x89, 0x96, 255 },
	.primary = { 0x35, 0x72, 0xb0, 255 },
	.on_primary = { 0xff, 0xff, 0xff, 255 },
	.border = { 0xdf, 0xe1, 0xe6, 255 },
	.hover = { 0xe6, 0xe8, 0xec, 255 },
	.selection = { 0x35, 0x72, 0xb0, 48 },
	.focus = { 0x35, 0x72, 0xb0, 255 },
	.danger = { 0xc9, 0x4a, 0x4a, 255 },
	.on_danger = { 0xff, 0xff, 0xff, 255 },
	.warning = { 0xb8, 0x7d, 0x28, 255 },
	.success = { 0x3d, 0x8b, 0x55, 255 },
	.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 40 } },
	.space = 4,
	.radius = { .sm = 2, .md = 4, .lg = 6 },
	.font_size = { .sm = 11, .md = 13, .lg = 15 },
	.dark = false,
};

<* Quiet cool-slate dark theme: low-contrast chrome, thin borders and a single slate-blue accent. *>
const Theme DARK_THEME = {
	.background = { 0x18, 0x1a, 0x1f, 255 },
	.surface = { 0x1e, 0x21, 0x27, 255 },
	.popover = { 0x24, 0x28, 0x30, 255 },
	.text = { 0xdc, 0xe0, 0xe8, 255 },
	.muted = { 0x6c, 0x73, 0x82, 255 },
	.primary = { 0x5b, 0x9b, 0xd5, 255 },
	.on_primary = { 0x12, 0x14, 0x18, 255 },
	.border = { 0x2c, 0x31, 0x3b, 255 },
	.hover = { 0x28, 0x2c, 0x34, 255 },
	.selection = { 0x5b, 0x9b, 0xd5, 58 },
	.focus = { 0x5b, 0x9b, 0xd5, 255 },
	.danger = { 0xd9, 0x6b, 0x6b, 255 },
	.on_danger = { 0x12, 0x14, 0x18, 255 },
	.warning = { 0xd9, 0xa6, 0x5b, 255 },
	.success = { 0x6c, 0xb5, 0x7c, 255 },
	.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 128 } },
	.space = 4,
	.radius = { .sm = 2, .md = 4, .lg = 6 },
	.font_size = { .sm = 11, .md = 13, .lg = 15 },
	.dark = true,
};

<* The look of the code editor for theme `t`: quiet canvas background, comfortable line height and an accent caret. *>
fn kit::TextLook editor_look(Theme* t) {
	return {
		.own_box = true,
		.box = {
			.px = t.space * 3,
			.py = t.space * 2,
			.bg = t.background,
			.line_height = EDITOR_LINE_HEIGHT,
			.scroll_bar = { .width = 6, .color = t.muted.alpha(72) },
		},
		.text = t.text,
		.muted = t.muted,
		.selection = t.selection,
		.caret = t.primary,
	};
}

<* The look of the editor's completion popup for theme `t`. *>
fn kit::TextLook completion_look(Theme* t) {
	return {
		.own_box = true,
		.box = {
			.py = t.space / 2,
			.bg = t.popover,
			.border = 1,
			.border_color = t.border,
			.rounded = t.radius.md,
			.shadow = t.shadow,
		},
		.text = t.text,
		.selection = t.hover,
	};
}

<*
 Quiet Zed-like splitter skin: blends with the sidebar surface at rest beside pane 1's 1px border while keeping the
 full 5px drag target, lighting up in the accent color on hover or drag.
*>
fn void workspace_split_skin(kit::Split* self, Cx* cx) {
	Theme* t = cx.theme();
	// shortcut: qbui gap headless::@splitter cannot draw a 1px divider inside its 5px drag hit area, remove when qbui has it
	headless::@splitter(
		cx,
		self,
		{
			.bg = t.surface,
			.hover = { .bg = t.primary.alpha(128) },
			.pressed = { .bg = t.primary },
		}
	);
}
