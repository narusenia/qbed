module qbed_theme_test @test;
import qbed, qbed::syntax, qbui, qbui::kit;

fn void light_and_dark_themes_have_distinct_surfaces_and_an_accent() {
	test::@check(!qbed::LIGHT_THEME.dark);
	test::@check(qbed::DARK_THEME.dark);
	test::@check(qbed::LIGHT_THEME.background != qbed::DARK_THEME.background);
	test::@check(qbed::LIGHT_THEME.background != qbed::LIGHT_THEME.surface);
	test::@check(qbed::DARK_THEME.background != qbed::DARK_THEME.surface);
	test::@check(qbed::DARK_THEME.primary.a == 255);
	test::@check(qbed::LIGHT_THEME.primary.a == 255);
}

fn void editor_look_uses_the_theme_canvas_and_accent_caret() {
	Theme dark = qbed::DARK_THEME;
	kit::TextLook look = qbed::editor_look(&dark);
	test::@check(look.own_box);
	test::eq(look.box.bg, dark.background);
	test::eq(look.box.line_height, qbed::EDITOR_LINE_HEIGHT);
	test::eq(look.text, dark.text);
	test::eq(look.muted, dark.muted);
	test::eq(look.selection, dark.selection);
	test::eq(look.caret, dark.primary);

	kit::TextLook popup = qbed::completion_look(&dark);
	test::@check(popup.own_box);
	test::eq(popup.box.bg, dark.popover);
	test::eq(popup.selection, dark.hover);
}

fn void component_looks_customize_sizes_formatting_and_auto_hide_scrollbars() {
	Theme dark = qbed::DARK_THEME;

	kit::DockLook dock = qbed::workspace_dock_look(&dark);
	test::eq(dock.strip.h, qbed::DOCK_TAB_HEIGHT);
	test::eq(dock.document_strip.scroll_bar.mode, ScrollBarMode.AUTO_HIDE);

	kit::FileTreeLook tree = qbed::workspace_file_tree_look(&dark);
	test::eq(tree.row_height, qbed::WORKSPACE_FILE_TREE_ROW_HEIGHT);
	test::eq(tree.indent, qbed::WORKSPACE_FILE_TREE_INDENT);
	test::eq(tree.list.scroll_bar.mode, ScrollBarMode.AUTO_HIDE);

	kit::CommandPaletteLook pal = qbed::workspace_palette_look(&dark);
	test::eq(pal.row_height, qbed::WORKSPACE_PALETTE_ROW_HEIGHT);
	test::eq(pal.header.h, 36f);
	test::eq(pal.list.scroll_bar.mode, ScrollBarMode.AUTO_HIDE);

	kit::MenuBarLook menu = qbed::workspace_menu_look(&dark);
	test::eq(menu.menu.min_w, 236f);
	test::@check(menu.format_keys);
}

fn void syntax_palettes_follow_light_and_dark_themes_with_distinct_colors() {
	Theme dark = qbed::DARK_THEME;
	Theme light = qbed::LIGHT_THEME;
	syntax::SyntaxPalette dp = qbed::syntax_palette(&dark);
	syntax::SyntaxPalette lp = qbed::syntax_palette(&light);
	test::eq(dp.keyword, qbed::DARK_SYNTAX.keyword);
	test::eq(lp.keyword, qbed::LIGHT_SYNTAX.keyword);
	test::@check(dp.keyword != lp.keyword);
	test::@check(dp.comment != dp.keyword);
	test::@check(dp.string != dp.number);
	test::eq(dp.color(PLAIN).a, (char)0);
	test::eq(dp.color(KEYWORD), dp.keyword);
	test::eq(lp.color(COMMENT), lp.comment);
}
