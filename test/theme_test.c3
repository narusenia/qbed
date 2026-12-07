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
