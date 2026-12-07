// Reusable modal fuzzy command palette / quick picker built on kit::TextField, headless::@modal, and uniform_list.
module kit_candidates;
import qbui, qbui::kit, qbui::kit::headless, qbui::entity, std::collections::list, std::math, std::os::env;

<* Default width of the command palette panel, in logical pixels. *>
const float PALETTE_WIDTH = 540;

<* Default maximum height of the command palette results list, in logical pixels. *>
const float PALETTE_MAX_HEIGHT = 340;

<* Default height of one result row in the command palette, in logical pixels. *>
const float PALETTE_ROW_HEIGHT = 30;

<* Default distance from the top edge of the window to the palette panel, in logical pixels. *>
const float PALETTE_TOP_OFFSET = 56;

<* Default font size for palette item labels, in logical pixels. *>
const float PALETTE_FONT_SIZE = 13;

<* Visual sizing overrides for CommandPalette; zero fields use the defaults. *>
struct CommandPaletteLook {
	float width;
	float max_height;
	float row_height;
	float top_offset;
	float font_size;
}

<* One selectable entry in a CommandPalette. *>
struct PaletteItem {
	String label; // primary display text
	String detail; // optional muted secondary text (e.g. parent directory)
	String shortcut; // optional right-aligned shortcut chord (e.g. "primary+s")
	String search_text; // optional text matched against the query; defaults to `label`
	bool disabled; // rendered muted and cannot be confirmed
}

<*
 Reusable modal fuzzy picker: shows a search input above a virtualized, keyboard-navigable filtered list.
 Opens with `open`, closes on Escape / backdrop click (sending `dismissed`) or Enter / row click (setting `chosen` and
 sending `changed`, wired via `kit::on_change`).
*>
struct CommandPalette {
	entity::Handle{kit::TextField} input;
	bool open;
	String empty_message; // heap string shown when no items match
	List{PaletteItem} items; // owned deep copies of the active item list
	List{FuzzyRank} filtered; // indices into `items` matching the current query
	sz highlighted; // index into `filtered`, or -1 when `filtered` is empty
	sz chosen; // index into `items` of the last confirmed item, or -1
	ulong last_revision; // last `input.revision` reflected in `filtered`
	Scroll scroll;
	bool revealing; // scroll `highlighted` into view on the next render
	CommandPaletteLook look;
	Kept changed; // sent when an item is confirmed; read `chosen` in the handler
	Kept dismissed; // sent when cancelled via Escape or clicking the backdrop
}

<* Create a closed CommandPalette with its internal TextField created in `app`. Free with the entity or `free`. *>
fn CommandPalette command_palette(App* app, CommandPaletteLook look = { }) {
	kit::TextField tf = kit::text_field("", "");
	tf.look_of = &palette_input_look;
	CommandPalette pal = {
		.input = entity::create(app, tf),
		.highlighted = -1,
		.chosen = -1,
		.look = look,
	};
	pal.items.init(mem);
	pal.filtered.init(mem);
	return pal;
}

<* Free all owned items, strings and listeners of the palette. *>
fn void CommandPalette.free(&self) {
	free_palette_items(&self.items);
	self.items.free();
	self.filtered.free();
	if (self.empty_message.ptr) self.empty_message.free(mem);
	self.changed.free();
	self.dismissed.free();
}

<*
 Register `on` (from `cx.on_click`) to run when the palette is dismissed without choosing an item.
 Call in the parent view's `render`, alongside `kit::on_change` for item confirmation.
*>
fn void on_palette_dismiss(Cx* cx, entity::Handle{CommandPalette} handle, On on) {
	cx.keep(&handle.get(cx)!!.dismissed, on);
}

<*
 Open the palette with deep copies of `items`, clear the query, focus its search input, and select the first enabled
 entry.
*>
fn void CommandPalette.open_items(
	&self,
	Cx* cx,
	PaletteItem[] items,
	String placeholder = "Type to search…",
	String empty_message = "No matching items"
) {
	free_palette_items(&self.items);
	foreach (item : items) {
		self.items.push(
			{
				.label = copy_non_empty(item.label),
				.detail = copy_non_empty(item.detail),
				.shortcut = copy_non_empty(item.shortcut),
				.search_text = copy_non_empty(item.search_text),
				.disabled = item.disabled,
			}
		);
	}
	replace_palette_string(&self.empty_message, empty_message);
	self.open = true;
	self.chosen = -1;
	self.scroll = { };
	self.revealing = false;

	self.input.@change(cx ; kit::TextField* tf) {
		tf.set_text("");
		if (tf.placeholder.ptr) tf.placeholder.free(tf.allocator);
		tf.placeholder = placeholder.copy(tf.allocator);
		self.last_revision = tf.revision;
	};
	refilter_palette(self, "");
	cx.focus(self.input);
}

<* Close the palette without sending `changed` or `dismissed`. *>
fn void CommandPalette.close(&self) {
	self.open = false;
	self.revealing = false;
}

<* Dismiss the palette as if Escape or the backdrop was pressed, sending `dismissed`. *>
fn void CommandPalette.dismiss(&self, Cx* cx) {
	if (!self.open) return cx.skip_render();
	self.open = false;
	self.revealing = false;
	cx.send(self.dismissed);
}

<* Move the highlight by `delta` rows, wrapping around and skipping disabled items when enabled ones exist. *>
fn void CommandPalette.step(&self, Cx* cx, int delta) {
	if (!self.open) return cx.skip_render();
	sync_query(self, cx);
	sz count = self.filtered.len();
	if (!count) return cx.skip_render();
	int dir = delta >= 0 ? 1 : -1;
	sz steps = (sz)(delta >= 0 ? delta : -delta);
	sz cur = self.highlighted >= 0 && self.highlighted < count ? self.highlighted : (dir > 0 ? count - 1 : 0);
	for (sz s = 0; s < steps; s++) {
		cur = next_row(self, cur, dir);
	}
	self.highlighted = cur;
	self.revealing = true;
}

<* Move the highlight by one page of visible rows, clamping at the ends. *>
fn void CommandPalette.page(&self, Cx* cx, int dir) {
	if (!self.open) return cx.skip_render();
	sync_query(self, cx);
	sz count = self.filtered.len();
	if (!count) return cx.skip_render();
	float row_h = self.look.row_height ?: PALETTE_ROW_HEIGHT;
	float max_h = self.look.max_height ?: PALETTE_MAX_HEIGHT;
	sz jump = math::max((sz)1, (sz)(max_h / row_h) - 1);
	sz cur = self.highlighted >= 0 ? self.highlighted : 0;
	sz target = math::clamp(cur + (sz)dir * jump, (sz)0, count - 1);
	self.highlighted = nearest_enabled(self, target, dir >= 0 ? 1 : -1);
	self.revealing = true;
}

<* Confirm the currently highlighted item if enabled, closing the palette and sending `changed`. *>
fn void CommandPalette.confirm(&self, Cx* cx) {
	if (!self.open) return cx.skip_render();
	sync_query(self, cx);
	if (self.highlighted < 0 || self.highlighted >= self.filtered.len()) return cx.skip_render();
	sz item_idx = self.filtered[self.highlighted].index;
	if (self.items[item_idx].disabled) return cx.skip_render();
	self.chosen = item_idx;
	self.open = false;
	self.revealing = false;
	cx.send(self.changed);
}

<* Confirm the filtered row at `row_index` when clicked, if enabled. *>
fn void CommandPalette.choose_row(&self, Cx* cx, usz row_index) {
	if (!self.open) return cx.skip_render();
	sync_query(self, cx);
	if (row_index >= (usz)self.filtered.len()) return cx.skip_render();
	sz item_idx = self.filtered[(sz)row_index].index;
	if (self.items[item_idx].disabled) {
		cx.focus(self.input);
		return cx.skip_render();
	}
	self.highlighted = (sz)row_index;
	self.chosen = item_idx;
	self.open = false;
	self.revealing = false;
	cx.send(self.changed);
}

<* Keep keyboard focus on the search input when clicking non-interactive chrome inside the palette card. *>
fn void CommandPalette.focus_input(&self, Cx* cx) {
	if (self.open) cx.focus(self.input);
	cx.skip_render();
}

<*
 Format a qbui chord string (such as `"primary+shift+p"`) for display on the current platform (`"⌘⇧P"` on macOS,
 `"Ctrl+Shift+P"` elsewhere). Unrecognized strings are copied verbatim into `allocator`.
*>
fn String format_chord(String text, Allocator allocator) {
	if (!text.len) return "";
	Chord? parsed = qbui::chord(text);
	if (catch parsed) return text.copy(allocator);

	DString out;
	out.init(allocator);
	if (env::DARWIN) {
		if (parsed.mods.ctrl) out.append("⌃");
		if (parsed.mods.alt) out.append("⌥");
		if (parsed.mods.shift) out.append("⇧");
		if (parsed.mods.cmd) out.append("⌘");
	} else {
		if (parsed.mods.ctrl) out.append("Ctrl+");
		if (parsed.mods.alt) out.append("Alt+");
		if (parsed.mods.shift) out.append("Shift+");
		if (parsed.mods.cmd) out.append("Super+");
	}
	append_key_name(&out, parsed.key);
	String result = out.copy_str(allocator);
	out.free();
	return result;
}

<* Render the command palette modal overlay when `open` is true, or an empty zero-size box when closed. *>
fn void CommandPalette.render(&self, Cx* cx) {
	if (!self.open) {
		cx.box();
		return;
	}
	kit::TextField* tf = self.input.get(cx)!!;
	if (tf.revision != self.last_revision) {
		self.last_revision = tf.revision;
		refilter_palette(self, tf.text());
	}
	String query = tf.text();
	Theme* t = cx.theme();
	float width = self.look.width ?: PALETTE_WIDTH;
	float max_h = self.look.max_height ?: PALETTE_MAX_HEIGHT;
	float row_h = self.look.row_height ?: PALETTE_ROW_HEIGHT;
	float top_offset = self.look.top_offset ?: PALETTE_TOP_OFFSET;
	float font_size = self.look.font_size ?: PALETTE_FONT_SIZE;

	headless::@modal(cx, cx.on_click(&CommandPalette.dismiss), { .flex = COLUMN }) {
		Style scrim = {
			.flex = COLUMN,
			.grow = 1,
			.align = CENTER,
			.justify = START,
			.pt = top_offset,
			.bg = { 0, 0, 0, 88 },
		};
		cx.@div(scrim, cx.on_click(&CommandPalette.dismiss)) {
			Style panel = {
				.flex = COLUMN,
				.w = width,
				.bg = t.popover,
				.border = 1,
				.border_color = t.border,
				.rounded = t.radius.lg,
				.shadow = t.shadow,
				.clip = true,
			};
			cx.@div(
				panel,
				cx.on_click(&CommandPalette.focus_input),
				cx.on_key("down", &CommandPalette.step, 1),
				cx.on_key("up", &CommandPalette.step, -1),
				cx.on_key("ctrl+n", &CommandPalette.step, 1),
				cx.on_key("ctrl+p", &CommandPalette.step, -1),
				cx.on_key("pagedown", &CommandPalette.page, 1),
				cx.on_key("pageup", &CommandPalette.page, -1),
				cx.on_key("enter", &CommandPalette.confirm)
			) {
				render_palette_header(self, cx, t);
				cx.box({ .h = 1, .bg = t.border });
				render_palette_results(self, cx, t, query, max_h, row_h, font_size);
			};
		};
	};
}

fn void render_palette_header(CommandPalette* self, Cx* cx, Theme* t) @private {
	Style header = {
		.flex = ROW,
		.align = CENTER,
		.h = 40,
		.px = t.space * 3,
		.gap = t.space * 2,
	};
	cx.@div(header) {
		cx.icon(Lucide.SEARCH, { .w = 15, .color = t.muted });
		cx.@div({ .flex = ROW, .align = CENTER, .grow = 1 }) {
			cx.view(self.input);
		};
	};
}

fn void render_palette_results(
	CommandPalette* self,
	Cx* cx,
	Theme* t,
	String query,
	float max_h,
	float row_h,
	float font_size
) @private {
	sz count = self.filtered.len();
	if (!count) {
		String msg = self.empty_message.len ? self.empty_message : "No matching items";
		cx.@div({ .flex = ROW, .align = CENTER, .h = row_h * 1.4f, .px = t.space * 3 }) {
			cx.text(msg, { .color = t.muted, .font_size = t.font_size.sm });
		};
		return;
	}
	float pad = t.space;
	float content_h = (float)count * row_h + pad * 2;
	float list_h = math::min(content_h, max_h);
	if (self.revealing && self.highlighted >= 0) {
		if (!self.scroll.view_h) self.scroll.view_h = list_h;
		self.scroll.reveal(0, pad + (float)self.highlighted * row_h, 1, row_h);
		self.revealing = false;
	}

	Style list_style = {
		.h = list_h,
		.py = pad,
		.scroll_bar = { .width = 6, .color = t.muted.alpha(72) },
	};
	cx.@uniform_list(&self.scroll, count, row_h, list_style ; sz idx) {
		sz item_idx = self.filtered[idx].index;
		PaletteItem* item = &self.items[item_idx];
		bool active = idx == self.highlighted && !item.disabled;
		Style row_style = {
			.flex = ROW,
			.align = CENTER,
			.h = row_h,
			.px = t.space * 3,
			.gap = t.space * 2,
			.bg = active ? t.selection : { },
			.hover = item.disabled ? (Hover) { } : (Hover) { .bg = active ? t.selection : t.hover },
			.cursor = item.disabled ? DEFAULT : POINTER,
		};
		cx.@div(row_style, cx.on_click(&CommandPalette.choose_row, (usz)idx)) {
			render_palette_label(cx, t, item, query, font_size);
			if (item.shortcut.len) {
				String badge = format_chord(item.shortcut, tmem);
				Style key_style = {
					.px = t.space * 1.5f,
					.py = 2,
					.rounded = t.radius.sm,
					.bg = t.surface,
					.border = 1,
					.border_color = t.border,
				};
				cx.@div(key_style) {
					cx.text(badge, { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
				};
			}
		};
	};
}

fn void render_palette_label(Cx* cx, Theme* t, PaletteItem* item, String query, float font_size) @private {
	Color label_color = item.disabled ? t.muted : t.text;
	cx.@div({ .flex = ROW, .align = CENTER, .grow = 1, .gap = t.space * 2, .clip = true }) {
		List{sz} positions;
		positions.tinit();
		bool highlight = false;
		if (query.len && !item.disabled) {
			FuzzyMatch m = fuzzy_match(query, item.label, &positions);
			highlight = m.matched && positions.len() > 0;
		}
		if (highlight) {
			render_highlighted_text(cx, item.label, positions.array_view(), label_color, t.primary, font_size);
		} else {
			cx.text(item.label, { .color = label_color, .font_size = font_size, .ellipsis = true });
		}
		if (item.detail.len) {
			cx.text(item.detail, { .color = t.muted, .font_size = t.font_size.sm, .ellipsis = true, .grow = 1 });
		}
	};
}

fn void render_highlighted_text(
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
			if (start > cursor) {
				cx.text(text[cursor:start - cursor], { .color = normal, .font_size = font_size, .nowrap = true });
			}
			sz end = start + 1;
			pi++;
			while (pi < positions.len && positions[pi] == end) {
				end++;
				pi++;
			}
			cx.text(text[start:end - start], { .color = accent, .font_size = font_size, .nowrap = true });
			cursor = end;
		}
		if (cursor < text.len) {
			cx.text(text[cursor..], { .color = normal, .font_size = font_size, .nowrap = true });
		}
	};
}

fn kit::TextLook palette_input_look(Theme* t) @private {
	return {
		.own_box = true,
		.box = { .h = 34, .grow = 1, .bg = { } },
		.text = t.text,
		.muted = t.muted,
		.selection = t.selection,
		.caret = t.primary,
	};
}

fn void sync_query(CommandPalette* self, Cx* cx) @private {
	kit::TextField* tf = self.input.get(cx)!!;
	if (tf.revision == self.last_revision) return;
	self.last_revision = tf.revision;
	refilter_palette(self, tf.text());
}

fn void refilter_palette(CommandPalette* self, String query) @private {
	@pool() {
		String[] candidates = mem::temp_array(String, self.items.len());
		foreach (i, &item : self.items) {
			candidates[i] = item.search_text.len ? item.search_text : item.label;
		}
		fuzzy_rank(query, candidates, &self.filtered);
	};
	self.scroll = { };
	self.revealing = false;
	if (!self.filtered.len()) {
		self.highlighted = -1;
		return;
	}
	self.highlighted = nearest_enabled(self, 0, 1);
}

fn sz next_row(CommandPalette* self, sz start, int dir) @private {
	sz count = self.filtered.len();
	for (sz step = 1; step <= count; step++) {
		sz idx = (start + (sz)dir * step + count * 2) % count;
		if (!self.items[self.filtered[idx].index].disabled) return idx;
	}
	return (start + (sz)dir + count) % count;
}

fn sz nearest_enabled(CommandPalette* self, sz start, int dir) @private {
	sz count = self.filtered.len();
	if (!self.items[self.filtered[start].index].disabled) return start;
	for (sz step = 1; step < count; step++) {
		sz idx = (start + (sz)dir * step + count * 2) % count;
		if (!self.items[self.filtered[idx].index].disabled) return idx;
	}
	return start;
}

fn void append_key_name(DString* out, Key key) @private {
	switch (key) {
		case ENTER: out.append(env::DARWIN ? "↩" : "Enter");
		case ESCAPE: out.append("Esc");
		case BACKSPACE: out.append(env::DARWIN ? "⌫" : "Backspace");
		case DELETE: out.append(env::DARWIN ? "⌦" : "Delete");
		case TAB: out.append(env::DARWIN ? "⇥" : "Tab");
		case SPACE: out.append("Space");
		case UP: out.append("↑");
		case DOWN: out.append("↓");
		case LEFT: out.append("←");
		case RIGHT: out.append("→");
		case HOME: out.append("Home");
		case END: out.append("End");
		case PAGE_UP: out.append("PgUp");
		case PAGE_DOWN: out.append("PgDn");
		case INSERT: out.append("Ins");
		default:
			if (key >= Key.F1 && key <= Key.F12) {
				out.appendf("F%d", (int)((uint)key - (uint)Key.F1 + 1));
			} else if ((uint)key >= 'a' && (uint)key <= 'z') {
				out.append_char((char)((uint)key - ('a' - 'A')));
			} else if ((uint)key > ' ' && (uint)key < 127) {
				out.append_char((char)key);
			}
	}
}

fn String copy_non_empty(String s) @private => s.len ? s.copy(mem) : (String) { };

fn void replace_palette_string(String* dst, String src) @private {
	if (dst.ptr == src.ptr && dst.len == src.len) return;
	String copy = copy_non_empty(src);
	if (dst.ptr) dst.free(mem);
	*dst = copy;
}

fn void free_palette_items(List{PaletteItem}* items) @private {
	foreach (&item : *items) {
		if (item.label.ptr) item.label.free(mem);
		if (item.detail.ptr) item.detail.free(mem);
		if (item.shortcut.ptr) item.shortcut.free(mem);
		if (item.search_text.ptr) item.search_text.free(mem);
	}
	items.clear();
}
