// Reusable closeable, horizontally-scrollable document tab strip built on qbui::kit::headless::@tab.
module kit_candidates;
import qbui, qbui::kit::headless;

<* Default height of a tab strip, in logical pixels. *>
const float TAB_STRIP_HEIGHT = 32;

<* Default font size for tab labels, in logical pixels. *>
const float TAB_STRIP_FONT_SIZE = 12;

<* One item shown in a TabStrip. *>
struct TabItem {
	ulong id; // stable non-zero key across renders
	String label; // primary tab title
	String detail; // optional muted disambiguator (e.g. parent folder name)
	bool modified; // draws a modified dot in the theme's accent color
}

<* Visual sizing overrides for `@tab_strip`; zero fields use the defaults. *>
struct TabStripLook {
	float height;
	float font_size;
}

<*
 Render a horizontally-scrollable strip of closeable tabs styled from `cx.theme()`, with optional trailing add button.
 Left-clicking or pressing Left/Right on a focused tab invokes `select_fn(cx, index)`; clicking a tab's close icon or
 middle-clicking the tab invokes `close_fn(cx, index)`.
*>
macro void @tab_strip(
	Cx* cx,
	TabItem[] items,
	sz active,
	Scroll* scroll,
	select_fn,
	close_fn,
	TabStripLook look = { },
	On on_add = { }
) {
	Theme* t = cx.theme();
	float height = look.height ?: TAB_STRIP_HEIGHT;
	float font_size = look.font_size ?: TAB_STRIP_FONT_SIZE;
	Style add_btn = {
		.w = 24,
		.h = 24,
		.align = CENTER,
		.justify = CENTER,
		.rounded = t.radius.sm,
		.hover = { .bg = t.hover },
		.cursor = POINTER,
	};

	cx.@div({ .flex = ROW, .align = CENTER, .grow = 1, .h = height, .bg = t.surface }) {
		cx.@div(
			{
				.flex = ROW,
				.grow = 1,
				.h = height,
				.scroll = scroll,
				.scroll_bar = { .width = 3, .color = t.muted.alpha(64) },
			}
		) {
			usz selected = active >= 0 ? (usz)active : 0;
			foreach (usz i, item : items) {
				bool is_active = (sz)i == active;
				Style tab_style = {
					.flex = COLUMN,
					.h = height,
					.bg = is_active ? t.background : t.surface,
					.hover = { .bg = is_active ? t.background : t.hover },
					.focused = { .border_color = t.focus },
					.cursor = POINTER,
					.key = item.id,
				};
				headless::@tab(cx, tab_style, i, (usz)items.len, selected, select_fn ; bool shown) {
					cx.box({ .h = 2, .bg = shown ? t.primary : { } });
					cx.@div(
						{
							.flex = ROW,
							.align = CENTER,
							.grow = 1,
							.pl = t.space * 2.5f,
							.pr = t.space * 1.5f,
							.gap = t.space * 1.5f,
						},
						cx.on_middle_click(close_fn, i)
					) {
						if (item.modified) cx.box({ .w = 6, .h = 6, .rounded = 3, .bg = t.primary });
						cx.text(
							item.label,
							{ .color = shown ? t.text : t.muted, .font_size = font_size, .nowrap = true }
						);
						if (item.detail.len) {
							cx.text(item.detail, { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
						}
						cx.@div(
							{
								.w = 18,
								.h = 18,
								.align = CENTER,
								.justify = CENTER,
								.rounded = t.radius.sm,
								.hover = { .bg = t.hover },
								.cursor = POINTER,
							},
							cx.on_click(close_fn, i)
						) {
							cx.icon(IconName.CLOSE, { .w = 10, .color = t.muted });
						};
					};
				};
				cx.box({ .w = 1, .h = height, .bg = t.border });
			}
		};
		if (on_add.envelope) {
			cx.@div({ .flex = ROW, .align = CENTER, .px = t.space }) {
				cx.@div(add_btn, on_add) {
					cx.icon(IconName.PLUS, { .w = 13, .color = t.muted });
				};
			};
		}
	};
}
