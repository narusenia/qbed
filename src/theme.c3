// qbed's quiet Zed-like light and dark themes, syntax palettes, and the look of its code editor.
module qbed;
import qbed::syntax, qbui, qbui::kit, qbui::kit::headless, std::collections::list;

<* Compact height of dock tab strips and the document tab bar, in logical pixels. *>
const float DOCK_TAB_HEIGHT = 26;

<* Compact height of one row in qbed's file tree sidebar, in logical pixels. *>
const float WORKSPACE_FILE_TREE_ROW_HEIGHT = 22;

<* Horizontal indentation per nesting level in qbed's file tree, in logical pixels. *>
const float WORKSPACE_FILE_TREE_INDENT = 12;

<* Compact height of one result row in qbed's command palette, in logical pixels. *>
const float WORKSPACE_PALETTE_ROW_HEIGHT = 26;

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

<* A named built-in theme preset pairing light and dark UI themes with their matching syntax palettes. *>
struct ThemePreset {
	String id; // canonical key used in `themes.json` `"preset"`
	String label; // display name shown in the Settings modal
	Theme light;
	Theme dark;
	syntax::SyntaxPalette light_syntax;
	syntax::SyntaxPalette dark_syntax;
}

<* Built-in Zed-inspired theme presets available out of the box and selectable from Settings or `themes.json`. *>
const ThemePreset[*] THEME_PRESETS = {
	{
		.id = "default",
		.label = "Slate",
		.light = LIGHT_THEME,
		.dark = DARK_THEME,
		.light_syntax = LIGHT_SYNTAX,
		.dark_syntax = DARK_SYNTAX,
	},
	{
		.id = "catppuccin",
		.label = "Catppuccin",
		.light = {
			.background = { 0xef, 0xf1, 0xf5, 255 },
			.surface = { 0xe6, 0xe9, 0xef, 255 },
			.popover = { 0xf9, 0xfa, 0xfc, 255 },
			.text = { 0x4c, 0x4f, 0x69, 255 },
			.muted = { 0x7c, 0x7f, 0x93, 255 },
			.primary = { 0x88, 0x39, 0xef, 255 },
			.on_primary = { 0xff, 0xff, 0xff, 255 },
			.border = { 0xcc, 0xd0, 0xda, 255 },
			.hover = { 0xdc, 0xe0, 0xe8, 255 },
			.selection = { 0x88, 0x39, 0xef, 48 },
			.focus = { 0x88, 0x39, 0xef, 255 },
			.danger = { 0xd2, 0x0f, 0x39, 255 },
			.on_danger = { 0xff, 0xff, 0xff, 255 },
			.warning = { 0xdf, 0x8e, 0x1d, 255 },
			.success = { 0x40, 0xa0, 0x2b, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 40 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = false,
		},
		.dark = {
			.background = { 0x1e, 0x1e, 0x2e, 255 },
			.surface = { 0x18, 0x18, 0x25, 255 },
			.popover = { 0x26, 0x26, 0x3a, 255 },
			.text = { 0xcd, 0xd6, 0xf4, 255 },
			.muted = { 0x7f, 0x84, 0x9c, 255 },
			.primary = { 0xcb, 0xa6, 0xf7, 255 },
			.on_primary = { 0x11, 0x11, 0x1b, 255 },
			.border = { 0x31, 0x32, 0x44, 255 },
			.hover = { 0x31, 0x32, 0x44, 255 },
			.selection = { 0xcb, 0xa6, 0xf7, 56 },
			.focus = { 0xcb, 0xa6, 0xf7, 255 },
			.danger = { 0xf3, 0x8b, 0xa8, 255 },
			.on_danger = { 0x11, 0x11, 0x1b, 255 },
			.warning = { 0xf9, 0xe2, 0xaf, 255 },
			.success = { 0xa6, 0xe3, 0xa1, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 140 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = true,
		},
		.light_syntax = {
			.comment = { 0x8c, 0x8f, 0xa1, 255 },
			.doc_comment = { 0x7c, 0x7f, 0x93, 255 },
			.keyword = { 0x88, 0x39, 0xef, 255 },
			.type = { 0xdf, 0x8e, 0x1d, 255 },
			.function = { 0x1e, 0x66, 0xf5, 255 },
			.string = { 0x40, 0xa0, 0x2b, 255 },
			.escape = { 0xea, 0x76, 0xcb, 255 },
			.number = { 0xfe, 0x64, 0x0b, 255 },
			.constant = { 0xfe, 0x64, 0x0b, 255 },
			.attribute = { 0x17, 0x92, 0x99, 255 },
			.property = { 0xd2, 0x0f, 0x39, 255 },
			.module_name = { 0x20, 0x9f, 0xb5, 255 },
			.operator = { 0x04, 0xa5, 0xe5, 255 },
			.punctuation = { 0x6c, 0x6f, 0x85, 255 },
			.heading = { 0x1e, 0x66, 0xf5, 255 },
			.emphasis = { 0x88, 0x39, 0xef, 255 },
			.strong = { 0xd2, 0x0f, 0x39, 255 },
			.link = { 0x17, 0x92, 0x99, 255 },
		},
		.dark_syntax = {
			.comment = { 0x6c, 0x70, 0x86, 255 },
			.doc_comment = { 0x7f, 0x84, 0x9c, 255 },
			.keyword = { 0xcb, 0xa6, 0xf7, 255 },
			.type = { 0xf9, 0xe2, 0xaf, 255 },
			.function = { 0x89, 0xb4, 0xfa, 255 },
			.string = { 0xa6, 0xe3, 0xa1, 255 },
			.escape = { 0xf5, 0xc2, 0xe7, 255 },
			.number = { 0xfa, 0xb3, 0x87, 255 },
			.constant = { 0xfa, 0xb3, 0x87, 255 },
			.attribute = { 0x94, 0xe2, 0xd5, 255 },
			.property = { 0xf3, 0x8b, 0xa8, 255 },
			.module_name = { 0x74, 0xc7, 0xec, 255 },
			.operator = { 0x89, 0xdc, 0xeb, 255 },
			.punctuation = { 0x93, 0x99, 0xb2, 255 },
			.heading = { 0x89, 0xb4, 0xfa, 255 },
			.emphasis = { 0xcb, 0xa6, 0xf7, 255 },
			.strong = { 0xf3, 0x8b, 0xa8, 255 },
			.link = { 0x94, 0xe2, 0xd5, 255 },
		},
	},
	{
		.id = "tokyo_night",
		.label = "Tokyo Night",
		.light = {
			.background = { 0xe1, 0xe2, 0xe7, 255 },
			.surface = { 0xd5, 0xd6, 0xdb, 255 },
			.popover = { 0xeb, 0xec, 0xf0, 255 },
			.text = { 0x37, 0x60, 0xbf, 255 },
			.muted = { 0x61, 0x72, 0xb0, 255 },
			.primary = { 0x2e, 0x7d, 0xe9, 255 },
			.on_primary = { 0xff, 0xff, 0xff, 255 },
			.border = { 0xc4, 0xc8, 0xda, 255 },
			.hover = { 0xcc, 0xd0, 0xde, 255 },
			.selection = { 0x2e, 0x7d, 0xe9, 48 },
			.focus = { 0x2e, 0x7d, 0xe9, 255 },
			.danger = { 0xf5, 0x2a, 0x65, 255 },
			.on_danger = { 0xff, 0xff, 0xff, 255 },
			.warning = { 0x8c, 0x6c, 0x3e, 255 },
			.success = { 0x58, 0x75, 0x39, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 40 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = false,
		},
		.dark = {
			.background = { 0x1a, 0x1b, 0x26, 255 },
			.surface = { 0x16, 0x16, 0x1e, 255 },
			.popover = { 0x24, 0x28, 0x3b, 255 },
			.text = { 0xc0, 0xca, 0xf5, 255 },
			.muted = { 0x56, 0x5f, 0x89, 255 },
			.primary = { 0x7a, 0xa2, 0xf7, 255 },
			.on_primary = { 0x15, 0x16, 0x1e, 255 },
			.border = { 0x29, 0x2e, 0x42, 255 },
			.hover = { 0x29, 0x2e, 0x42, 255 },
			.selection = { 0x7a, 0xa2, 0xf7, 56 },
			.focus = { 0x7a, 0xa2, 0xf7, 255 },
			.danger = { 0xf7, 0x76, 0x8e, 255 },
			.on_danger = { 0x15, 0x16, 0x1e, 255 },
			.warning = { 0xe0, 0xaf, 0x68, 255 },
			.success = { 0x9e, 0xce, 0x6a, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 148 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = true,
		},
		.light_syntax = {
			.comment = { 0x84, 0x8c, 0xb5, 255 },
			.doc_comment = { 0x61, 0x72, 0xb0, 255 },
			.keyword = { 0x98, 0x54, 0xf1, 255 },
			.type = { 0x18, 0x80, 0x92, 255 },
			.function = { 0x2e, 0x7d, 0xe9, 255 },
			.string = { 0x58, 0x75, 0x39, 255 },
			.escape = { 0x00, 0x71, 0x97, 255 },
			.number = { 0xb1, 0x5c, 0x00, 255 },
			.constant = { 0xb1, 0x5c, 0x00, 255 },
			.attribute = { 0x00, 0x71, 0x97, 255 },
			.property = { 0xf5, 0x2a, 0x65, 255 },
			.module_name = { 0x2e, 0x7d, 0xe9, 255 },
			.operator = { 0x00, 0x6a, 0x83, 255 },
			.punctuation = { 0x61, 0x72, 0xb0, 255 },
			.heading = { 0x2e, 0x7d, 0xe9, 255 },
			.emphasis = { 0x98, 0x54, 0xf1, 255 },
			.strong = { 0xb1, 0x5c, 0x00, 255 },
			.link = { 0x18, 0x80, 0x92, 255 },
		},
		.dark_syntax = {
			.comment = { 0x56, 0x5f, 0x89, 255 },
			.doc_comment = { 0x6c, 0x78, 0xa8, 255 },
			.keyword = { 0xbb, 0x9a, 0xf7, 255 },
			.type = { 0x2a, 0xc3, 0xde, 255 },
			.function = { 0x7a, 0xa2, 0xf7, 255 },
			.string = { 0x9e, 0xce, 0x6a, 255 },
			.escape = { 0x89, 0xdd, 0xff, 255 },
			.number = { 0xff, 0x9e, 0x64, 255 },
			.constant = { 0xff, 0x9e, 0x64, 255 },
			.attribute = { 0x7d, 0xcf, 0xff, 255 },
			.property = { 0x73, 0xda, 0xca, 255 },
			.module_name = { 0x7a, 0xa2, 0xf7, 255 },
			.operator = { 0x89, 0xdd, 0xff, 255 },
			.punctuation = { 0x78, 0x7c, 0x99, 255 },
			.heading = { 0x7a, 0xa2, 0xf7, 255 },
			.emphasis = { 0xbb, 0x9a, 0xf7, 255 },
			.strong = { 0xe0, 0xaf, 0x68, 255 },
			.link = { 0x73, 0xda, 0xca, 255 },
		},
	},
	{
		.id = "gruvbox",
		.label = "Gruvbox",
		.light = {
			.background = { 0xfb, 0xf1, 0xc7, 255 },
			.surface = { 0xf2, 0xe5, 0xbc, 255 },
			.popover = { 0xf9, 0xf5, 0xd7, 255 },
			.text = { 0x3c, 0x38, 0x36, 255 },
			.muted = { 0x7c, 0x6f, 0x64, 255 },
			.primary = { 0xb5, 0x76, 0x14, 255 },
			.on_primary = { 0xfb, 0xf1, 0xc7, 255 },
			.border = { 0xd5, 0xc4, 0xa1, 255 },
			.hover = { 0xeb, 0xdb, 0xb2, 255 },
			.selection = { 0xb5, 0x76, 0x14, 48 },
			.focus = { 0xb5, 0x76, 0x14, 255 },
			.danger = { 0xcc, 0x24, 0x1d, 255 },
			.on_danger = { 0xfb, 0xf1, 0xc7, 255 },
			.warning = { 0xd7, 0x99, 0x21, 255 },
			.success = { 0x79, 0x74, 0x0e, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 44 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = false,
		},
		.dark = {
			.background = { 0x1d, 0x20, 0x21, 255 },
			.surface = { 0x28, 0x28, 0x28, 255 },
			.popover = { 0x32, 0x30, 0x2f, 255 },
			.text = { 0xeb, 0xdb, 0xb2, 255 },
			.muted = { 0x92, 0x83, 0x74, 255 },
			.primary = { 0xfa, 0xbd, 0x2f, 255 },
			.on_primary = { 0x1d, 0x20, 0x21, 255 },
			.border = { 0x3c, 0x38, 0x36, 255 },
			.hover = { 0x3c, 0x38, 0x36, 255 },
			.selection = { 0xfa, 0xbd, 0x2f, 52 },
			.focus = { 0xfa, 0xbd, 0x2f, 255 },
			.danger = { 0xfb, 0x49, 0x34, 255 },
			.on_danger = { 0x1d, 0x20, 0x21, 255 },
			.warning = { 0xfe, 0x80, 0x19, 255 },
			.success = { 0xb8, 0xbb, 0x26, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 148 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = true,
		},
		.light_syntax = {
			.comment = { 0x92, 0x83, 0x74, 255 },
			.doc_comment = { 0x7c, 0x6f, 0x64, 255 },
			.keyword = { 0x9d, 0x00, 0x06, 255 },
			.type = { 0xb5, 0x76, 0x14, 255 },
			.function = { 0x07, 0x66, 0x78, 255 },
			.string = { 0x79, 0x74, 0x0e, 255 },
			.escape = { 0xaf, 0x3a, 0x03, 255 },
			.number = { 0x8f, 0x3f, 0x71, 255 },
			.constant = { 0x8f, 0x3f, 0x71, 255 },
			.attribute = { 0x42, 0x7b, 0x58, 255 },
			.property = { 0x07, 0x66, 0x78, 255 },
			.module_name = { 0x42, 0x7b, 0x58, 255 },
			.operator = { 0xaf, 0x3a, 0x03, 255 },
			.punctuation = { 0x66, 0x5c, 0x54, 255 },
			.heading = { 0x79, 0x74, 0x0e, 255 },
			.emphasis = { 0x8f, 0x3f, 0x71, 255 },
			.strong = { 0xaf, 0x3a, 0x03, 255 },
			.link = { 0x07, 0x66, 0x78, 255 },
		},
		.dark_syntax = {
			.comment = { 0x92, 0x83, 0x74, 255 },
			.doc_comment = { 0xa8, 0x99, 0x84, 255 },
			.keyword = { 0xfb, 0x49, 0x34, 255 },
			.type = { 0xfa, 0xbd, 0x2f, 255 },
			.function = { 0x83, 0xa5, 0x98, 255 },
			.string = { 0xb8, 0xbb, 0x26, 255 },
			.escape = { 0xfe, 0x80, 0x19, 255 },
			.number = { 0xd3, 0x86, 0x9b, 255 },
			.constant = { 0xd3, 0x86, 0x9b, 255 },
			.attribute = { 0x8e, 0xc0, 0x7c, 255 },
			.property = { 0x83, 0xa5, 0x98, 255 },
			.module_name = { 0x8e, 0xc0, 0x7c, 255 },
			.operator = { 0xfe, 0x80, 0x19, 255 },
			.punctuation = { 0xa8, 0x99, 0x84, 255 },
			.heading = { 0xb8, 0xbb, 0x26, 255 },
			.emphasis = { 0xd3, 0x86, 0x9b, 255 },
			.strong = { 0xfe, 0x80, 0x19, 255 },
			.link = { 0x83, 0xa5, 0x98, 255 },
		},
	},
	{
		.id = "nord",
		.label = "Nord",
		.light = {
			.background = { 0xec, 0xef, 0xf4, 255 },
			.surface = { 0xe5, 0xe9, 0xf0, 255 },
			.popover = { 0xf4, 0xf6, 0xf9, 255 },
			.text = { 0x2e, 0x34, 0x40, 255 },
			.muted = { 0x67, 0x72, 0x87, 255 },
			.primary = { 0x5e, 0x81, 0xac, 255 },
			.on_primary = { 0xec, 0xef, 0xf4, 255 },
			.border = { 0xd8, 0xde, 0xe9, 255 },
			.hover = { 0xd8, 0xde, 0xe9, 255 },
			.selection = { 0x5e, 0x81, 0xac, 48 },
			.focus = { 0x5e, 0x81, 0xac, 255 },
			.danger = { 0xbf, 0x61, 0x6a, 255 },
			.on_danger = { 0xff, 0xff, 0xff, 255 },
			.warning = { 0xd0, 0x87, 0x70, 255 },
			.success = { 0x6e, 0x9a, 0x5c, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 38 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = false,
		},
		.dark = {
			.background = { 0x24, 0x29, 0x33, 255 },
			.surface = { 0x2e, 0x34, 0x40, 255 },
			.popover = { 0x35, 0x3c, 0x4a, 255 },
			.text = { 0xec, 0xef, 0xf4, 255 },
			.muted = { 0x7b, 0x88, 0xa1, 255 },
			.primary = { 0x88, 0xc0, 0xd0, 255 },
			.on_primary = { 0x24, 0x29, 0x33, 255 },
			.border = { 0x3b, 0x42, 0x52, 255 },
			.hover = { 0x3b, 0x42, 0x52, 255 },
			.selection = { 0x88, 0xc0, 0xd0, 56 },
			.focus = { 0x88, 0xc0, 0xd0, 255 },
			.danger = { 0xbf, 0x61, 0x6a, 255 },
			.on_danger = { 0xec, 0xef, 0xf4, 255 },
			.warning = { 0xeb, 0xcb, 0x8b, 255 },
			.success = { 0xa3, 0xbe, 0x8c, 255 },
			.shadow = { .y = 4, .blur = 14, .color = { 0, 0, 0, 140 } },
			.space = 4,
			.radius = { .sm = 2, .md = 4, .lg = 6 },
			.font_size = { .sm = 11, .md = 13, .lg = 15 },
			.dark = true,
		},
		.light_syntax = {
			.comment = { 0x7b, 0x88, 0xa1, 255 },
			.doc_comment = { 0x61, 0x6e, 0x88, 255 },
			.keyword = { 0x5e, 0x81, 0xac, 255 },
			.type = { 0x4f, 0x8f, 0x8e, 255 },
			.function = { 0x3b, 0x6e, 0xa5, 255 },
			.string = { 0x5c, 0x8a, 0x4e, 255 },
			.escape = { 0xb4, 0x69, 0x50, 255 },
			.number = { 0x9b, 0x5c, 0x91, 255 },
			.constant = { 0x9b, 0x5c, 0x91, 255 },
			.attribute = { 0x4f, 0x8f, 0x8e, 255 },
			.property = { 0xbf, 0x61, 0x6a, 255 },
			.module_name = { 0x5e, 0x81, 0xac, 255 },
			.operator = { 0x5e, 0x81, 0xac, 255 },
			.punctuation = { 0x67, 0x72, 0x87, 255 },
			.heading = { 0x3b, 0x6e, 0xa5, 255 },
			.emphasis = { 0x9b, 0x5c, 0x91, 255 },
			.strong = { 0xbf, 0x61, 0x6a, 255 },
			.link = { 0x4f, 0x8f, 0x8e, 255 },
		},
		.dark_syntax = {
			.comment = { 0x61, 0x6e, 0x88, 255 },
			.doc_comment = { 0x7b, 0x88, 0xa1, 255 },
			.keyword = { 0x81, 0xa1, 0xc1, 255 },
			.type = { 0x8f, 0xbc, 0xbb, 255 },
			.function = { 0x88, 0xc0, 0xd0, 255 },
			.string = { 0xa3, 0xbe, 0x8c, 255 },
			.escape = { 0xd0, 0x87, 0x70, 255 },
			.number = { 0xb4, 0x8e, 0xad, 255 },
			.constant = { 0xb4, 0x8e, 0xad, 255 },
			.attribute = { 0x8f, 0xbc, 0xbb, 255 },
			.property = { 0xeb, 0xcb, 0x8b, 255 },
			.module_name = { 0x88, 0xc0, 0xd0, 255 },
			.operator = { 0x81, 0xa1, 0xc1, 255 },
			.punctuation = { 0x91, 0x9c, 0xb0, 255 },
			.heading = { 0x88, 0xc0, 0xd0, 255 },
			.emphasis = { 0xb4, 0x8e, 0xad, 255 },
			.strong = { 0xeb, 0xcb, 0x8b, 255 },
			.link = { 0x8f, 0xbc, 0xbb, 255 },
		},
	},
};

<* Look up a built-in ThemePreset by canonical `id` (case-insensitive); returns NOT_FOUND when unknown. *>
fn ThemePreset? find_theme_preset(String id) {
	foreach (preset : THEME_PRESETS) {
		if (preset.id.compare_to_ignore_case(id) == 0) return preset;
	}
	return NOT_FOUND~;
}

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
			.scroll_bar = { .width = 5, .color = t.muted.alpha(36) },
		},
		.text = t.text,
		.muted = t.muted,
		.selection = t.selection,
		.caret = t.primary,
	};
}

<* Compact Zed-like dock look for theme `t`: tighter tab height, padding and smaller panel and document titles. *>
fn headless::DockLook workspace_dock_look(Theme* t) {
	headless::DockLook look = kit::dock_look(t);
	look.strip.h = DOCK_TAB_HEIGHT;
	look.document_strip.h = DOCK_TAB_HEIGHT;
	look.document_strip.scroll_bar = { .width = 2, .color = t.muted.alpha(56) };
	look.sheet_header.h = DOCK_TAB_HEIGHT;
	look.label.px = t.space * 1.75f;
	look.label.gap = t.space;
	look.tab_strip.label.pl = t.space * 2;
	look.tab_strip.label.pr = t.space * 1.25f;
	look.tab_strip.label.gap = t.space * 1.25f;
	look.icon.w = t.font_size.sm + 1;
	look.title.font_size = t.font_size.sm;
	look.shown_title.font_size = t.font_size.sm;
	look.detail.font_size = t.font_size.sm;
	look.close_button.w = 16;
	look.close_button.h = 16;
	return look;
}

<* Compact Zed-like toast stack positioned cleanly above the 28px status bar. *>
const kit::ToastStack WORKSPACE_TOAST_STACK = {
	...kit::TOAST_STACK,
	.offset = 36,
	.width = 324,
	.gap = 8,
	.peek = 8,
};

<* Compact Zed-like toast card look for theme `t`. *>
fn kit::ToastLook workspace_toast_look(Theme* t) {
	kit::ToastLook look = kit::toast_look(t);
	look.card.gap = t.space * 2;
	look.card.p = t.space * 2.5f;
	look.card.rounded = t.radius.md;
	look.icon.w = 15;
	look.title.font_size = t.font_size.sm + 1;
	look.description.font_size = t.font_size.sm;
	look.action.px = t.space * 2;
	look.action.py = t.space * 0.75f;
	look.action.rounded = t.radius.sm;
	look.close_button.w = 18;
	look.close_button.h = 18;
	look.close_icon.w = 11;
	return look;
}

<* The look of the editor's completion popup for theme `t`, bounded in width so long signatures stay readable. *>
fn kit::TextLook completion_look(Theme* t) {
	return {
		.own_box = true,
		.box = {
			.min_w = 200,
			.max_w = 440,
			.py = t.space / 2,
			.bg = t.popover,
			.border = 1,
			.border_color = t.border,
			.rounded = t.radius.md,
			.shadow = t.shadow,
			.clip = true,
			.font_size = t.font_size.sm + 1,
		},
		.text = t.text,
		.selection = t.hover,
	};
}

<* Compact text-field look for inline editor bars (Find in File and Go to Line) in theme `t`. *>
fn kit::TextLook inline_field_look(Theme* t) {
	return {
		.own_box = true,
		.box = {
			.h = 24,
			.px = t.space * 2,
			.py = t.space * 0.75f,
			.bg = t.background,
			.border = 1,
			.border_color = t.border,
			.rounded = t.radius.sm,
			.focused = { .border_color = t.focus },
			.font_size = t.font_size.sm + 1,
		},
		.text = t.text,
		.muted = t.muted,
		.selection = t.selection,
		.caret = t.primary,
	};
}

<* Compact Zed-like title bar look for theme `t`. *>
fn headless::TitleBarLook workspace_title_bar_look(Theme* t) {
	headless::TitleBarLook look = kit::title_bar_look(t);
	look.content.px = t.space * 2.5f;
	look.content.gap = t.space * 1.5f;
	look.title.font_size = t.font_size.sm;
	look.detail.font_size = t.font_size.sm;
	look.modified = { .w = 6, .h = 6, .rounded = 3, .bg = t.primary };
	return look;
}

<* Compact Zed-like file tree skin: dense 22px rows, subtle 2px active left indicator and thin scrollbar. *>
fn void workspace_file_tree_skin(kit::FileTree* self, Cx* cx) {
	Theme* t = cx.theme();
	if (!self.root.len) {
		cx.@div({ .flex = COLUMN, .grow = 1, .p = t.space * 3, .gap = t.space }) {
			cx.text("No folder open", { .color = t.muted, .font_size = t.font_size.sm });
		};
		return;
	}
	if (!self.rows.len()) {
		cx.@div({ .flex = COLUMN, .grow = 1, .p = t.space * 3 }) {
			cx.text("Empty folder", { .color = t.muted, .font_size = t.font_size.sm });
		};
		return;
	}
	float font_size = t.font_size.sm + 1;
	Style list_style = {
		.grow = 1,
		.py = t.space,
		.scroll_bar = { .width = 4, .color = t.muted.alpha(44) },
	};
	headless::@file_tree_list(cx, self, list_style, WORKSPACE_FILE_TREE_ROW_HEIGHT ; sz index) {
		bool active = self.is_active(index);
		Style row_style = {
			.flex = ROW,
			.align = CENTER,
			.pr = t.space * 2,
			.bg = active ? t.selection : { },
			.hover = { .bg = active ? t.selection : t.hover },
			.cursor = POINTER,
		};
		headless::@file_tree_row(cx, self, row_style, index ; kit::FileTreeRow* entry, bool is_active) {
			cx.box({ .w = 2, .h = WORKSPACE_FILE_TREE_ROW_HEIGHT, .bg = is_active ? t.primary : { } });
			cx.@div(
				{
					.flex = ROW,
					.align = CENTER,
					.grow = 1,
					.pl = t.space * 1.5f + (float)entry.depth * WORKSPACE_FILE_TREE_INDENT,
					.gap = t.space * 1.25f,
					.clip = true,
				}
			) {
				if (entry.is_dir) {
					cx.icon(entry.expanded ? Lucide.CHEVRON_DOWN : Lucide.CHEVRON_RIGHT, { .w = 11, .color = t.muted });
					cx.icon(entry.expanded ? Lucide.FOLDER_OPEN : Lucide.FOLDER, { .w = 13, .color = t.muted });
				} else {
					cx.box({ .w = 11 });
					Icon icon = self.icon_of ? self.icon_of(entry) : { };
					if (icon.is_empty()) icon = kit::file_icon(entry.name);
					cx.icon(icon, { .w = 12, .color = is_active ? t.primary : t.muted });
				}
				cx.text(
					entry.name,
					{
						.color = is_active ? t.text : t.text.alpha(230),
						.font_size = font_size,
						.ellipsis = true,
						.grow = 1
					}
				);
			};
		};
	};
}

<*
 Compact Zed-like command palette skin: tight 26px rows, left highlight accent, fuzzy match highlights and key pills.
*>
fn void workspace_palette_skin(kit::CommandPalette* self, Cx* cx) {
	Theme* t = cx.theme();
	Style scrim = {
		.flex = COLUMN,
		.grow = 1,
		.align = CENTER,
		.justify = START,
		.pt = self.look.top_offset ?: 48,
		.bg = { 0, 0, 0, 92 },
	};
	Style panel = {
		.flex = COLUMN,
		.w = self.look.width ?: kit::PALETTE_WIDTH,
		.bg = t.popover,
		.border = 1,
		.border_color = t.border,
		.rounded = t.radius.md,
		.shadow = t.shadow,
		.clip = true,
	};
	headless::@palette(cx, self, scrim, panel) {
		cx.@div({ .flex = ROW, .align = CENTER, .h = 36, .px = t.space * 3, .gap = t.space * 2 }) {
			cx.icon(Lucide.SEARCH, { .w = 14, .color = t.muted });
			cx.@div({ .flex = ROW, .align = CENTER, .grow = 1 }) {
				cx.view(self.input);
			};
		};
		cx.box({ .h = 1, .bg = t.border });
		render_workspace_palette_results(self, cx, t, self.query(cx), self.look.font_size ?: t.font_size.sm + 1);
	};
}

fn void render_workspace_palette_results(
	kit::CommandPalette* self,
	Cx* cx,
	Theme* t,
	String query,
	float font_size
) @private {
	if (!self.filtered.len()) {
		String msg = self.empty_message.len ? self.empty_message : "No matching items";
		float row_h = self.look.row_height ?: WORKSPACE_PALETTE_ROW_HEIGHT;
		cx.@div({ .flex = ROW, .align = CENTER, .h = row_h * 1.4f, .px = t.space * 3 }) {
			cx.text(msg, { .color = t.muted, .font_size = t.font_size.sm });
		};
		return;
	}
	Style list_style = { .py = t.space, .scroll_bar = { .width = 4, .color = t.muted.alpha(56) } };
	headless::@palette_list(cx, self, list_style ; sz row) {
		kit::PaletteItem* item = &self.items[self.filtered[row].index];
		bool active = row == self.highlighted && !item.disabled;
		Style row_style = {
			.flex = ROW,
			.align = CENTER,
			.pr = t.space * 3,
			.gap = t.space * 2,
			.bg = active ? t.selection : { },
			.hover = item.disabled ? (Hover) { } : (Hover) { .bg = active ? t.selection : t.hover },
			.cursor = item.disabled ? DEFAULT : POINTER,
		};
		headless::@palette_row(cx, self, row_style, row ; kit::PaletteItem* unused, bool highlighted) {
			float row_h = self.look.row_height ?: WORKSPACE_PALETTE_ROW_HEIGHT;
			cx.box({ .w = 2, .h = row_h, .bg = highlighted ? t.primary : { } });
			render_workspace_palette_label(cx, t, item, query, font_size, highlighted);
			if (item.shortcut.len) {
				String badge = kit::format_chord(item.shortcut, tmem);
				cx.@div({ .px = t.space * 1.5f, .py = 1, .rounded = t.radius.sm, .bg = t.surface }) {
					cx.text(badge, { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
				};
			}
		};
	};
}

fn void render_workspace_palette_label(
	Cx* cx,
	Theme* t,
	kit::PaletteItem* item,
	String query,
	float font_size,
	bool highlighted
) @private {
	Color label_color = item.disabled ? t.muted : t.text;
	cx.@div({ .flex = ROW, .align = CENTER, .grow = 1, .pl = t.space * 2, .gap = t.space * 1.75f, .clip = true }) {
		if (!item.icon.is_empty()) cx.icon(item.icon, { .w = font_size, .color = highlighted ? t.primary : t.muted });
		List{sz} positions;
		positions.tinit();
		bool matched = false;
		if (query.len && !item.disabled) {
			kit::FuzzyMatch m = kit::fuzzy_match(query, item.label, &positions);
			matched = m.matched && positions.len() > 0;
		}
		if (matched) {
			render_workspace_highlighted_text(
				cx,
				item.label,
				positions.array_view(),
				label_color,
				t.primary,
				font_size
			);
		} else {
			cx.text(item.label, { .color = label_color, .font_size = font_size, .ellipsis = true });
		}
		if (item.detail.len) {
			cx.text(item.detail, { .color = t.muted, .font_size = t.font_size.sm, .ellipsis = true, .grow = 1 });
		}
	};
}

fn void render_workspace_highlighted_text(
	Cx* cx,
	String text,
	sz[] positions,
	Color normal,
	Color accent,
	float font_size
) @private {
	cx.@div({ .flex = ROW, .align = CENTER, .clip = true }) {
		sz cursor = 0;
		sz pi = 0;
		while (pi < positions.len) {
			sz start = positions[pi];
			if (start > cursor) cx.text(
				text[cursor:start - cursor],
				{ .color = normal, .font_size = font_size, .nowrap = true }
			);
			sz end = start + 1;
			while (end < text.len && (text[end] & 0xC0) == 0x80) end++;
			pi++;
			while (pi < positions.len && positions[pi] == end) {
				end++;
				while (end < text.len && (text[end] & 0xC0) == 0x80) end++;
				pi++;
			}
			cx.text(text[start:end - start], { .color = accent, .font_size = font_size, .nowrap = true });
			cursor = end;
		}
		if (cursor < text.len) cx.text(text[cursor..], { .color = normal, .font_size = font_size, .nowrap = true });
	};
}

<*
 Compact Zed-like menu bar and context menu skin: tight rows, generous width, edge-to-edge dividers and formatted
 shortcuts.
*>
fn void workspace_menu_skin(kit::MenuBar* self, Cx* cx) {
	Theme* t = cx.theme();
	Menus* m = &cx.app.menus;
	bool bar = m.support == NONE && m.bar.len;
	if (!bar && !m.context_open) {
		cx.box();
		return;
	}

	cx.@div({ .flex = ROW, .bg = bar ? t.surface : { }, .px = t.space, .border_color = t.border }) {
		if (bar) {
			foreach (i, &menu : m.bar) {
				Style title = {
					.px = t.space * 1.5f,
					.py = t.space / 2,
					.rounded = t.radius.sm,
					.hover = { .bg = t.hover },
				};
				headless::@menu_title(cx, self, title, (int)i ; bool open) {
					cx.text(menu.label, { .font_size = t.font_size.sm + 1, .nowrap = true });
					if (open) {
						headless::@menu_popup(cx, { .side = BELOW, .gap = 2 }, { }) {
							render_workspace_menu_items(self, cx, m, menu.items, 0);
						};
					}
				};
			}
		}
		if (m.context_open) {
			headless::@menu_popup(cx, { .x = m.context_x, .y = m.context_y, .w = 1, .h = 1, .in_window = true }, { }) {
				render_workspace_menu_items(self, cx, m, m.context, 0);
			};
		}
	};
}

fn void render_workspace_menu_items(kit::MenuBar* self, Cx* cx, Menus* m, MenuItem[] items, int depth) @private {
	Theme* t = cx.theme();
	cx.@div(
		{
			.flex = COLUMN,
			.min_w = 236,
			.py = t.space,
			.bg = t.popover,
			.border = 1,
			.border_color = t.border,
			.rounded = t.radius.md,
			.shadow = t.shadow,
		}
	) {
		bool marks = false;
		foreach (&item : items) if (item.checked || !item.icon.is_empty()) marks = true;
		foreach (i, &item : items) {
			if (!item.label.len && !item.items.len) {
				cx.box({ .h = 1, .my = t.space, .bg = t.border });
				continue;
			}
			Color color = item.disabled ? t.muted : t.text;
			Style row = {
				.flex = ROW,
				.align = CENTER,
				.gap = t.space * 2,
				.mx = t.space,
				.px = t.space * 2.5f,
				.py = t.space * 0.85f,
				.rounded = t.radius.sm,
			};
			if (!item.disabled) {
				row.hover = { .bg = t.hover };
				row.cursor = POINTER;
			}
			headless::@menu_item(cx, self, row, item, depth, (int)i ; bool open) {
				if (item.checked) {
					cx.icon(IconName.CHECK, { .w = 12, .color = color });
				} else if (!item.icon.is_empty()) {
					cx.icon(item.icon, { .w = 12, .color = item.disabled ? color : t.muted });
				} else if (marks) {
					cx.box({ .w = 12 });
				}
				cx.textf(
					"%s%s",
					item.label,
					item.items.len ? " ›" : "",
					style: { .color = color, .font_size = t.font_size.sm + 1, .nowrap = true, .grow = 1 }
				);
				if (item.keys.len) {
					cx.text(
						kit::format_chord(item.keys, tmem),
						{ .ml = t.space * 6, .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
					);
				}
				if (open) {
					cx.@popup({ .side = RIGHT, .gap = 2 }, { }) {
						render_workspace_menu_items(self, cx, m, item.items, depth + 1);
					};
				}
			};
		}
	};
}
