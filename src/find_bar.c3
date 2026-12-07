// Inline Find in File and Go to Line bars, match scanning, and in-editor match highlighting.
module qbed;
import qbui, qbui::entity, qbui::kit, qbui::kit::headless, rope, std::collections::list, std::math;

<* Maximum match count scanned before displaying "1000+" in the Find bar. *>
const sz FIND_COUNT_CAP = 1000;

<* One byte range `[start, end)` matched by Find in File. *>
struct FindMatch {
	sz start;
	sz end;
}

<* Match count summary shown in the Find bar (`current` is 1-based, or 0 when selection is not on a match). *>
struct FindSummary {
	sz total;
	sz current;
	bool capped;
}

<* Shared search query state read by `workspace_editor_highlight` to highlight matches on visible lines. *>
struct FindState {
	bool active;
	bool case_sensitive;
	String query; // heap-owned search term
}

<* Free the heap query owned by `self`. *>
fn void FindState.free(&self) {
	if (self.query.ptr) self.query.free(mem);
	*self = { };
}

<*
 Find the next (`forward == true`) or previous (`forward == false`) occurrence of `needle` in `haystack` starting from
 byte offset `from`, wrapping around the ends. Returns NOT_FOUND when `needle` is empty or does not occur.
*>
fn FindMatch? find_match(String haystack, String needle, sz from, bool case_sensitive, bool forward) {
	if (!needle.len || haystack.len < needle.len) return NOT_FOUND~;
	sz limit = haystack.len - needle.len;
	sz start = math::clamp(from, (sz)0, haystack.len);
	if (forward) {
		for (sz i = start; i <= limit; i++) {
			if (match_at(haystack, needle, i, case_sensitive)) return { i, i + needle.len };
		}
		sz wrap_end = math::min(start, limit + 1);
		for (sz i = 0; i < wrap_end; i++) {
			if (match_at(haystack, needle, i, case_sensitive)) return { i, i + needle.len };
		}
		return NOT_FOUND~;
	}
	sz back_start = start > 0 ? math::min(start - 1, limit) : limit;
	for (sz i = back_start; i >= 0; i--) {
		if (match_at(haystack, needle, i, case_sensitive)) return { i, i + needle.len };
	}
	for (sz i = limit; i > back_start; i--) {
		if (match_at(haystack, needle, i, case_sensitive)) return { i, i + needle.len };
	}
	return NOT_FOUND~;
}

<*
 Count matches of `needle` in `haystack` (up to `FIND_COUNT_CAP`) and locate which match covers `[sel_start, sel_end)`.
*>
fn FindSummary summarize_find_matches(String haystack, String needle, sz sel_start, sz sel_end, bool case_sensitive) {
	FindSummary summary;
	if (!needle.len || haystack.len < needle.len) return summary;
	sz limit = haystack.len - needle.len;
	sz i = 0;
	while (i <= limit) {
		if (match_at(haystack, needle, i, case_sensitive)) {
			if (summary.total >= FIND_COUNT_CAP) {
				summary.capped = true;
				break;
			}
			summary.total++;
			if (i == sel_start && i + needle.len == sel_end) summary.current = summary.total;
			i += needle.len;
		} else {
			i++;
		}
	}
	return summary;
}

<* Parse a 1-based `"line"` or `"line:column"` specification; returns false when empty or invalid. *>
fn bool parse_line_column(String input, sz* line_out, sz* col_out) {
	String trimmed = input.trim();
	if (!trimmed.len) return false;
	String line_part = trimmed;
	String col_part = "";
	if (try colon = trimmed.index_of_char(':')) {
		line_part = trimmed[:colon].trim();
		col_part = trimmed[colon + 1..].trim();
	}
	long? line_val = line_part.to_long();
	if (catch line_val) return false;
	if (line_val <= 0) return false;
	long col_val = 1;
	if (col_part.len) {
		long? parsed_col = col_part.to_long();
		if (catch parsed_col) return false;
		if (parsed_col <= 0) return false;
		col_val = parsed_col;
	}
	*line_out = (sz)line_val;
	*col_out = (sz)col_val;
	return true;
}

<* Overlay soft background highlights onto `runs` for every occurrence of `find.query` in `line`. *>
fn void overlay_find_runs(FindState* find, Theme* theme, String line, List{TextRun}* runs) {
	if (!find || !find.active || !find.query.len || line.len < find.query.len) return;
	Color bg = theme.warning.alpha(64);
	sz limit = line.len - find.query.len;
	sz i = 0;
	while (i <= limit) {
		if (match_at(line, find.query, i, find.case_sensitive)) {
			apply_bg_span_to_runs(runs, i, i + find.query.len, bg);
			i += find.query.len;
		} else {
			i++;
		}
	}
}

<* Open the inline Find bar, pre-filling any single-line editor selection and focusing the search field. *>
fn void Workspace.open_find(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	self.goto_open = false;
	self.find_open = true;

	Tab* tab = self.active_tab();
	@pool() {
		String seed = tab ? single_line_selection(tab.editor.get(cx)!!) : "";
		self.find_input.@change(cx ; kit::TextField* tf) {
			if (seed.len) tf.set_text(seed);
			tf.act(cx, kit::TextAction.SELECT_ALL);
		};
	};
	sync_find_state(self, cx);
	cx.focus(self.find_input);
}

<* Close the inline Find or Go to Line bar and return focus to the active editor. *>
fn void Workspace.close_inline_bar(&self, Cx* cx) {
	if (!self.find_open && !self.goto_open) return;
	self.find_open = false;
	self.goto_open = false;
	sync_find_state(self, cx);
	restore_editor_focus(self, cx);
}

<*
 React to changes in the Find input field: highlight matches and jump to the nearest match from the selection start.
*>
fn void Workspace.find_query_changed(&self, Cx* cx) {
	sync_find_state(self, cx);
	if (!self.find_open) return;
	step_find_match(self, cx, forward: true, stay_on_current: true);
}

<* Jump to the next match of the current Find query (or open the Find bar when empty). *>
fn void Workspace.find_next(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (!self.find_input.get(cx)!!.text().len) {
		self.open_find(cx);
		return;
	}
	step_find_match(self, cx, forward: true, stay_on_current: false);
}

<* Jump to the previous match of the current Find query (or open the Find bar when empty). *>
fn void Workspace.find_prev(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (!self.find_input.get(cx)!!.text().len) {
		self.open_find(cx);
		return;
	}
	step_find_match(self, cx, forward: false, stay_on_current: false);
}

<* Toggle case sensitivity for Find in File and re-evaluate matches. *>
fn void Workspace.toggle_find_case(&self, Cx* cx) {
	self.find_case_sensitive = !self.find_case_sensitive;
	sync_find_state(self, cx);
	step_find_match(self, cx, forward: true, stay_on_current: true);
	cx.focus(self.find_input);
}

<* Open the inline Go to Line bar, pre-filled with the active caret's current line number. *>
fn void Workspace.open_go_to_line(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	self.find_open = false;
	self.goto_open = true;
	sync_find_state(self, cx);

	Tab* tab = self.active_tab();
	CaretPosition pos = tab ? caret_position(tab.editor.get(cx)!!) : (CaretPosition) { 1, 1 };
	@pool() {
		String seed = string::tformat("%d", pos.line);
		self.goto_input.@change(cx ; kit::TextField* tf) {
			tf.set_text(seed);
			tf.act(cx, kit::TextAction.SELECT_ALL);
		};
	};
	cx.focus(self.goto_input);
}

<* Jump the active editor's caret to the `line[:column]` typed in the Go to Line input and close the bar. *>
fn void Workspace.submit_go_to_line(&self, Cx* cx) {
	Tab* tab = self.active_tab();
	if (!tab) return;
	sz line = 0;
	sz col = 0;
	String raw = self.goto_input.get(cx)!!.text();
	if (!parse_line_column(raw, &line, &col)) {
		self.set_status("Enter a line number, e.g. 42 or 42:10", is_error: true);
		return;
	}
	tab.editor.@change(cx ; kit::Editor* ed) {
		rope::Rope* r = &ed.buffer.text;
		sz lines = r.line_count();
		sz target_line = math::clamp(line - 1, (sz)0, lines > 0 ? lines - 1 : 0);
		sz line_start = r.line_start(target_line);
		sz line_end = target_line + 1 < lines ? r.line_start(target_line + 1) - 1 : r.len();
		sz offset = utf8_column_offset(r, line_start, line_end, col - 1);
		ed.set_caret(offset);
		reveal_editor_caret(ed, cx);
	};
	tab.syntax.pending_reveal = true;
	self.goto_open = false;
	self.set_status("");
	cx.focus(tab.editor);
}

fn void render_inline_editor_bar(Workspace* self, Cx* cx, Theme* t, Tab* active) @private {
	if (!active || (!self.find_open && !self.goto_open)) return;
	if (self.find_open) {
		render_find_bar(self, cx, t, active);
	} else {
		render_goto_bar(self, cx, t, active);
	}
	cx.box({ .h = 1, .bg = t.border });
}

fn void render_find_bar(Workspace* self, Cx* cx, Theme* t, Tab* active) @private {
	kit::Editor* ed = active.editor.get(cx)!!;
	String query = self.find_input.get(cx)!!.text();
	FindSummary summary;
	if (query.len) {
		sz sel_start = 0;
		sz sel_end = 0;
		if (ed.selections.len()) {
			kit::Selection s = ed.selections[ed.primary];
			sel_start = math::min(s.anchor, s.caret);
			sel_end = math::max(s.anchor, s.caret);
		}
		summary = summarize_find_matches(ed.text(tmem), query, sel_start, sel_end, self.find_case_sensitive);
	}

	Style bar = {
		.flex = ROW,
		.align = CENTER,
		.gap = t.space * 1.5f,
		.px = t.space * 2,
		.py = t.space,
		.bg = t.surface,
	};
	cx.@div(
		bar,
		cx.on_key("escape", &Workspace.close_inline_bar),
		cx.on_key("enter", &Workspace.find_next),
		cx.on_key("shift+enter", &Workspace.find_prev)
	) {
		cx.icon(Lucide.SEARCH, { .w = 13, .color = t.muted });
		cx.view(self.find_input);
		if (query.len) {
			String counter;
			if (!summary.total) {
				counter = "No matches";
			} else if (summary.capped) {
				counter = summary.current > 0 ? string::tformat("%d / %d+", summary.current, FIND_COUNT_CAP)
					: string::tformat("%d+", FIND_COUNT_CAP);
			} else if (summary.current > 0) {
				counter = string::tformat("%d / %d", summary.current, summary.total);
			} else {
				counter = string::tformat("%d found", summary.total);
			}
			cx.text(
				counter,
				{ .color = summary.total ? t.muted : t.danger, .font_size = t.font_size.sm, .nowrap = true }
			);
		}
		Style case_btn = {
			.px = t.space * 1.5f,
			.h = 22,
			.align = CENTER,
			.justify = CENTER,
			.rounded = t.radius.sm,
			.bg = self.find_case_sensitive ? t.selection : { },
			.border = 1,
			.border_color = self.find_case_sensitive ? t.primary : t.border,
			.hover = { .bg = self.find_case_sensitive ? t.selection : t.hover },
			.cursor = POINTER,
		};
		kit::@tooltip(cx, "Match Case") {
			headless::@button(cx, case_btn, cx.on_click(&Workspace.toggle_find_case)) {
				cx.text(
					"Aa",
					{
						.color = self.find_case_sensitive ? t.text : t.muted,
						.font_size = t.font_size.sm,
						.nowrap = true,
					}
				);
			};
		};
		render_inline_icon_btn(
			cx,
			t,
			qbui::icon(Lucide.CHEVRON_UP),
			"Previous Match",
			cx.on_click(&Workspace.find_prev)
		);
		render_inline_icon_btn(cx, t, qbui::icon(Lucide.CHEVRON_DOWN), "Next Match", cx.on_click(&Workspace.find_next));
		cx.box({ .grow = 1 });
		render_inline_icon_btn(cx, t, qbui::icon(Lucide.X), "Close", cx.on_click(&Workspace.close_inline_bar));
	};
}

fn void render_goto_bar(Workspace* self, Cx* cx, Theme* t, Tab* active) @private {
	sz lines = active.editor.get(cx)!!.buffer.text.line_count();
	Style bar = {
		.flex = ROW,
		.align = CENTER,
		.gap = t.space * 1.5f,
		.px = t.space * 2,
		.py = t.space,
		.bg = t.surface,
	};
	cx.@div(bar, cx.on_key("escape", &Workspace.close_inline_bar), cx.on_key("enter", &Workspace.submit_go_to_line)) {
		cx.icon(Lucide.HASH, { .w = 13, .color = t.muted });
		cx.view(self.goto_input);
		cx.textf("of %d lines", lines, style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
		kit::button(cx, "Go", cx.on_click(&Workspace.submit_go_to_line), GHOST);
		cx.box({ .grow = 1 });
		render_inline_icon_btn(cx, t, qbui::icon(Lucide.X), "Close", cx.on_click(&Workspace.close_inline_bar));
	};
}

fn void render_inline_icon_btn(Cx* cx, Theme* t, Icon icon, String tip, On on) @private {
	Style style = {
		.w = 22,
		.h = 22,
		.align = CENTER,
		.justify = CENTER,
		.rounded = t.radius.sm,
		.hover = { .bg = t.hover },
		.cursor = POINTER,
	};
	kit::@tooltip(cx, tip) {
		headless::@button(cx, style, on) {
			cx.icon(icon, { .w = 13, .color = t.muted });
		};
	};
}

fn void sync_find_state(Workspace* self, Cx* cx) @private {
	if (!self.find_state) return;
	String query = self.find_input.get(cx)!!.text();
	self.find_state.active = self.find_open && query.len > 0;
	self.find_state.case_sensitive = self.find_case_sensitive;
	replace_string(&self.find_state.query, query);
	foreach (&tab : self.tabs) (void)tab.editor.notify(cx);
}

fn void step_find_match(Workspace* self, Cx* cx, bool forward, bool stay_on_current) @private {
	Tab* tab = self.active_tab();
	if (!tab) return;
	String query = self.find_input.get(cx)!!.text();
	if (!query.len) return;
	@pool() {
		kit::Editor* ed = tab.editor.get(cx)!!;
		String text = ed.text(tmem);
		sz from = 0;
		if (ed.selections.len()) {
			kit::Selection s = ed.selections[ed.primary];
			sz low = math::min(s.anchor, s.caret);
			sz high = math::max(s.anchor, s.caret);
			from = forward ? (stay_on_current ? low : high) : low;
		}
		FindMatch? m = find_match(text, query, from, self.find_case_sensitive, forward);
		if (catch m) return;
		tab.editor.@change(cx ; kit::Editor* e) {
			e.selections.clear();
			e.selections.push({ .anchor = m.start, .caret = m.end });
			e.primary = 0;
			reveal_editor_caret(e, cx);
		};
		tab.syntax.pending_reveal = true;
	};
}

fn String single_line_selection(kit::Editor* ed) @private {
	if (!ed || !ed.selections.len()) return "";
	kit::Selection s = ed.selections[ed.primary];
	sz a = math::min(s.anchor, s.caret);
	sz b = math::max(s.anchor, s.caret);
	if (b <= a || b - a > 128) return "";
	String sel = ed.buffer.text.copy(tmem, a, b);
	if (sel.contains("\n") || sel.contains("\r")) return "";
	return sel;
}

fn bool match_at(String haystack, String needle, sz at, bool case_sensitive) @private {
	if (case_sensitive) return haystack[at:needle.len] == needle;
	for (sz j = 0; j < needle.len; j++) {
		if (haystack[at + j].to_lower() != needle[j].to_lower()) return false;
	}
	return true;
}

fn sz utf8_column_offset(rope::Rope* r, sz line_start, sz line_end, sz col_zero_based) @private {
	sz offset = line_start;
	sz col = 0;
	while (offset < line_end && col < col_zero_based) {
		offset++;
		while (offset < line_end && (r.byte_at(offset) & 0xC0) == 0x80) offset++;
		col++;
	}
	return offset;
}

fn void apply_bg_span_to_runs(List{TextRun}* runs, sz start, sz end, Color bg) @private {
	List{TextRun} merged;
	merged.tinit(runs.len() + 4);
	sz cursor = start;
	foreach (run : *runs) {
		if (run.end <= start || run.start >= end) {
			if (cursor < end && run.start >= end) {
				merged.push({ .start = cursor, .end = end, .background = bg });
				cursor = end;
			}
			merged.push(run);
			continue;
		}
		if (run.start < start) {
			TextRun before = run;
			before.end = start;
			merged.push(before);
		}
		sz ov_start = math::max(run.start, start);
		sz ov_end = math::min(run.end, end);
		if (cursor < ov_start) {
			merged.push({ .start = cursor, .end = ov_start, .background = bg });
		}
		TextRun mid = run;
		mid.start = ov_start;
		mid.end = ov_end;
		mid.background = bg;
		merged.push(mid);
		cursor = ov_end;
		if (run.end > end) {
			TextRun after = run;
			after.start = end;
			merged.push(after);
		}
	}
	if (cursor < end) {
		merged.push({ .start = cursor, .end = end, .background = bg });
	}
	runs.clear();
	foreach (r : merged) runs.push(r);
}
