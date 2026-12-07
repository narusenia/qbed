// qbed's quiet Zed-like light and dark themes, syntax palettes, and the look of its code editor.
module qbed;
import qbed::syntax, qbui, qbui::kit, qbui::kit::headless;

<* Compact height of dock tab strips and the document tab bar, in logical pixels. *>
const float DOCK_TAB_HEIGHT = 26;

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

<* Quiet Zed-inspired light syntax palette, paired with LIGHT_THEME. *>
const syntax::SyntaxPalette LIGHT_SYNTAX = {
	.comment = { 0x83, 0x89, 0x96, 255 },
	.doc_comment = { 0x6a, 0x72, 0x80, 255 },
	.keyword = { 0xa6, 0x26, 0xa4, 255 },
	.type = { 0x98, 0x68, 0x01, 255 },
	.function = { 0x2f, 0x6f, 0xb3, 255 },
	.string = { 0x3b, 0x82, 0x45, 255 },
	.escape = { 0x01, 0x84, 0xbc, 255 },
	.number = { 0xb3, 0x62, 0x1d, 255 },
	.constant = { 0xb0, 0x5b, 0x18, 255 },
	.attribute = { 0x01, 0x84, 0xbc, 255 },
	.property = { 0xc4, 0x3e, 0x42, 255 },
	.module_name = { 0x35, 0x72, 0xb0, 255 },
	.operator = { 0x57, 0x5e, 0x6b, 255 },
	.punctuation = { 0x6d, 0x74, 0x82, 255 },
	.heading = { 0x2f, 0x6f, 0xb3, 255 },
	.emphasis = { 0xa6, 0x26, 0xa4, 255 },
	.strong = { 0x98, 0x68, 0x01, 255 },
	.link = { 0x01, 0x84, 0xbc, 255 },
};

<* Quiet Zed-inspired dark syntax palette, paired with DARK_THEME. *>
const syntax::SyntaxPalette DARK_SYNTAX = {
	.comment = { 0x6c, 0x73, 0x82, 255 },
	.doc_comment = { 0x7f, 0x89, 0x9b, 255 },
	.keyword = { 0xc6, 0x78, 0xdd, 255 },
	.type = { 0xe5, 0xc0, 0x7b, 255 },
	.function = { 0x61, 0xaf, 0xef, 255 },
	.string = { 0x98, 0xc3, 0x79, 255 },
	.escape = { 0x56, 0xb6, 0xc2, 255 },
	.number = { 0xd1, 0x9a, 0x66, 255 },
	.constant = { 0xcf, 0x8f, 0x5c, 255 },
	.attribute = { 0x56, 0xb6, 0xc2, 255 },
	.property = { 0xe0, 0x6c, 0x75, 255 },
	.module_name = { 0x74, 0xad, 0xe8, 255 },
	.operator = { 0x9b, 0xa3, 0xb2, 255 },
	.punctuation = { 0x88, 0x90, 0xa0, 255 },
	.heading = { 0x61, 0xaf, 0xef, 255 },
	.emphasis = { 0xc6, 0x78, 0xdd, 255 },
	.strong = { 0xe5, 0xc0, 0x7b, 255 },
	.link = { 0x56, 0xb6, 0xc2, 255 },
};

<* The syntax color palette matching `t` (dark or light). *>
fn syntax::SyntaxPalette syntax_palette(Theme* t) => t.dark ? DARK_SYNTAX : LIGHT_SYNTAX;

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

<* Compact Zed-like dock look for theme `t`: tighter tab height, padding and smaller panel titles. *>
fn headless::DockLook workspace_dock_look(Theme* t) {
	headless::DockLook look = kit::dock_look(t);
	look.strip.h = DOCK_TAB_HEIGHT;
	look.sheet_header.h = DOCK_TAB_HEIGHT;
	look.label.px = t.space * 1.75f;
	look.label.gap = t.space;
	look.icon.w = t.font_size.sm;
	look.title.font_size = t.font_size.sm;
	look.shown_title.font_size = t.font_size.sm;
	return look;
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
