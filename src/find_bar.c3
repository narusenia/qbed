// Inline Find & Replace and Go to Line bars, cached match scanning, and in-editor match highlighting.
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

<* Cached `FindSummary` keyed by active tab revision, selection and query so idle renders avoid full-text copies. *>
struct FindSummaryCache {
	bool valid;
	ulong tab_id;
	ulong revision;
	sz sel_start;
	sz sel_end;
	bool case_sensitive;
	bool whole_word;
	String query; // heap-owned copy of the last counted query
	FindSummary summary;
}

<* Free heap memory owned by `self`. *>
fn void FindSummaryCache.free(&self) {
	if (self.query.ptr) self.query.free(mem);
	*self = { };
}

<* Shared search query state read by `workspace_editor_highlight` to highlight matches on visible lines. *>
struct FindState {
	bool active;
	bool case_sensitive;
	bool whole_word;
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
fn FindMatch? find_match(
	String haystack,
	String needle,
	sz from,
	bool case_sensitive,
	bool forward,
	bool whole_word = false
) {
	if (!needle.len || haystack.len < needle.len) return NOT_FOUND~;
	sz limit = haystack.len - needle.len;
	sz start = math::clamp(from, (sz)0, haystack.len);
	if (forward) {
		for (sz i = start; i <= limit; i++) {
			if (match_at(haystack, needle, i, case_sensitive, whole_word)) return { i, i + needle.len };
		}
		sz wrap_end = math::min(start, limit + 1);
		for (sz i = 0; i < wrap_end; i++) {
			if (match_at(haystack, needle, i, case_sensitive, whole_word)) return { i, i + needle.len };
		}
		return NOT_FOUND~;
	}
	sz back_start = start > 0 ? math::min(start - 1, limit) : limit;
	for (sz i = back_start; i >= 0; i--) {
		if (match_at(haystack, needle, i, case_sensitive, whole_word)) return { i, i + needle.len };
	}
	for (sz i = limit; i > back_start; i--) {
		if (match_at(haystack, needle, i, case_sensitive, whole_word)) return { i, i + needle.len };
	}
	return NOT_FOUND~;
}

<*
 Count matches of `needle` in `haystack` (up to `FIND_COUNT_CAP`) and locate which match covers `[sel_start, sel_end)`.
*>
fn FindSummary summarize_find_matches(
	String haystack,
	String needle,
	sz sel_start,
	sz sel_end,
	bool case_sensitive,
	bool whole_word = false
) {
	FindSummary summary;
	if (!needle.len || haystack.len < needle.len) return summary;
	sz limit = haystack.len - needle.len;
	sz i = 0;
	while (i <= limit) {
		if (match_at(haystack, needle, i, case_sensitive, whole_word)) {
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

<*
 Replace every non-overlapping match of `query` in `text` with `replacement`, returning the result allocated in
 `allocator` and writing the number of replacements into `count_out` when non-null.
*>
fn String replace_all_matches(
	Allocator allocator,
	String text,
	String query,
	String replacement,
	bool case_sensitive,
	bool whole_word = false,
	sz* count_out = null
) {
	if (count_out) *count_out = 0;
	if (!query.len || text.len < query.len) return text.copy(allocator);
	DString out;
	out.init(allocator, text.len);
	sz limit = text.len - query.len;
	sz i = 0;
	sz last = 0;
	sz count = 0;
	while (i <= limit) {
		if (match_at(text, query, i, case_sensitive, whole_word)) {
			if (i > last) out.append(text[last:i - last]);
			out.append(replacement);
			count++;
			i += query.len;
			last = i;
		} else {
			i++;
		}
	}
	if (last < text.len) out.append(text[last..]);
	if (count_out) *count_out = count;
	String copy = out.str_view().copy(allocator);
	out.free();
	return copy;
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
		if (match_at(line, find.query, i, find.case_sensitive, find.whole_word)) {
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

<* Open the inline Find & Replace bar, pre-filling any single-line selection and focusing the replace or find field. *>
fn void Workspace.open_replace(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	self.replace_open = true;
	self.open_find(cx);
	if (self.find_input.get(cx)!!.text().len) {
		self.replace_input.@change(cx ; kit::TextField* tf) {
			tf.act(cx, kit::TextAction.SELECT_ALL);
		};
		cx.focus(self.replace_input);
	}
}

<* Toggle visibility of the Replace row inside the inline Find bar. *>
fn void Workspace.toggle_replace_row(&self, Cx* cx) {
	self.replace_open = !self.replace_open;
	if (self.replace_open) {
		cx.focus(self.replace_input);
	} else {
		cx.focus(self.find_input);
	}
}

<* Close the inline Find or Go to Line bar and return focus to the active editor. *>
fn void Workspace.close_inline_bar(&self, Cx* cx) {
	if (!self.find_open && !self.goto_open) return;
	self.find_open = false;
	self.replace_open = false;
	self.goto_open = false;
	sync_find_state(self, cx);
	restore_editor_focus(self, cx);
}

<* Return keyboard focus to the active editor if one is open. *>
fn void Workspace.focus_active_editor(&self, Cx* cx) => restore_editor_focus(self, cx);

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

<* Toggle whole-word matching for Find in File and re-evaluate matches. *>
fn void Workspace.toggle_find_whole_word(&self, Cx* cx) {
	self.find_whole_word = !self.find_whole_word;
	sync_find_state(self, cx);
	step_find_match(self, cx, forward: true, stay_on_current: true);
	cx.focus(self.find_input);
}

<*
 Replace the currently selected match in the active editor with `self.replace_input` and advance to the next match.
 If the selection is not currently on a match, selects the next match first without replacing.
*>
fn void Workspace.replace_current(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	String query = self.find_input.get(cx)!!.text();
	if (!query.len) return;
	String replacement = self.replace_input.get(cx)!!.text();

	bool replaced = false;
	@pool() {
		kit::Editor* ed = tab.editor.get(cx)!!;
		String text = ed.text(tmem);
		kit::Selection s = ed.selection();
		sz low = math::min(s.anchor, s.caret);
		sz high = math::max(s.anchor, s.caret);
		if (high - low == query.len && match_at(text, query, low, self.find_case_sensitive, self.find_whole_word)) {
			tab.editor.@change(cx ; kit::Editor* e) {
				e.edit(replacement);
			};
			replaced = true;
		}
	};
	if (replaced) {
		self.find_cache.valid = false;
		lsp_on_editor_changed(self, cx, tab);
		step_find_match(self, cx, forward: true, stay_on_current: true);
	} else {
		step_find_match(self, cx, forward: true, stay_on_current: true);
	}
}

<* Replace all occurrences of the current Find query in the active editor as a single undoable step. *>
fn void Workspace.replace_all(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	String query = self.find_input.get(cx)!!.text();
	if (!query.len) return;
	String replacement = self.replace_input.get(cx)!!.text();

	sz count = 0;
	@pool() {
		kit::Editor* ed = tab.editor.get(cx)!!;
		String text = ed.text(tmem);
		String updated = replace_all_matches(
			tmem,
			text,
			query,
			replacement,
			self.find_case_sensitive,
			self.find_whole_word,
			&count
		);
		if (!count) {
			self.set_status("No matches to replace");
			return;
		}
		tab.editor.@change(cx ; kit::Editor* e) {
			sz old_caret = e.caret();
			e.begin_edit();
			e.selections.clear();
			e.selections.push({ 0, e.buffer.text.len() });
			e.primary = 0;
			e.insert(updated);
			sz clamped = math::min(old_caret, e.buffer.text.len());
			e.select(clamped, clamped);
		};
	};
	self.find_cache.valid = false;
	lsp_on_editor_changed(self, cx, tab);
	@pool() {
		self.set_status(string::tformat("Replaced %d %s", count, count == 1 ? "occurrence" : "occurrences"));
	};
}

<* Open the inline Go to Line bar, pre-filled with the active caret's current line number. *>
fn void Workspace.open_go_to_line(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	self.find_open = false;
	self.replace_open = false;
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
	record_nav_point(self, cx);
	tab.editor.@change(cx ; kit::Editor* ed) {
		rope::Rope* r = &ed.buffer.text;
		sz lines = r.line_count();
		sz target_line = math::clamp(line - 1, (sz)0, lines > 0 ? lines - 1 : 0);
		sz line_start = r.line_start(target_line);
		sz line_end = target_line + 1 < lines ? r.line_start(target_line + 1) - 1 : r.len();
		sz offset = utf8_column_offset(r, line_start, line_end, col - 1);
		ed.select(offset, offset);
	};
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

fn FindSummary cached_find_summary(Workspace* self, Tab* active, kit::Editor* ed, String query) @private {
	if (!query.len) return { };
	kit::Selection s = ed.selection();
	sz sel_start = math::min(s.anchor, s.caret);
	sz sel_end = math::max(s.anchor, s.caret);
	FindSummaryCache* c = &self.find_cache;
	if (c.valid && c.tab_id == active.id && c.revision == ed.revision && c.sel_start == sel_start
		&& c.sel_end == sel_end
		&& c.case_sensitive == self.find_case_sensitive
		&& c.whole_word == self.find_whole_word
		&& c.query == query) {
		return c.summary;
	}
	FindSummary summary = summarize_find_matches(
		ed.text(tmem),
		query,
		sel_start,
		sel_end,
		self.find_case_sensitive,
		self.find_whole_word
	);
	c.valid = true;
	c.tab_id = active.id;
	c.revision = ed.revision;
	c.sel_start = sel_start;
	c.sel_end = sel_end;
	c.case_sensitive = self.find_case_sensitive;
	c.whole_word = self.find_whole_word;
	replace_string(&c.query, query);
	c.summary = summary;
	return summary;
}

fn void render_find_bar(Workspace* self, Cx* cx, Theme* t, Tab* active) @private {
	kit::Editor* ed = active.editor.get(cx)!!;
	String query = self.find_input.get(cx)!!.text();
	FindSummary summary = cached_find_summary(self, active, ed, query);

	cx.@div({ .flex = COLUMN, .bg = t.surface }) {
		Style row = {
			.flex = ROW,
			.align = CENTER,
			.gap = t.space * 1.5f,
			.px = t.space * 2,
			.py = t.space,
		};
		cx.@div(
			row,
			cx.on_key("escape", &Workspace.close_inline_bar),
			cx.on_key("enter", &Workspace.find_next),
			cx.on_key("shift+enter", &Workspace.find_prev)
		) {
			render_inline_icon_btn(
				cx,
				t,
				qbui::icon(self.replace_open ? Lucide.CHEVRON_DOWN : Lucide.CHEVRON_RIGHT),
				"Toggle Replace",
				cx.on_click(&Workspace.toggle_replace_row)
			);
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
			render_search_flag_btn(
				cx,
				t,
				"Aa",
				"Match Case",
				self.find_case_sensitive,
				cx.on_click(&Workspace.toggle_find_case)
			);
			render_search_flag_btn(
				cx,
				t,
				"Ab",
				"Match Whole Word",
				self.find_whole_word,
				cx.on_click(&Workspace.toggle_find_whole_word)
			);
			render_inline_icon_btn(
				cx,
				t,
				qbui::icon(Lucide.CHEVRON_UP),
				"Previous Match",
				cx.on_click(&Workspace.find_prev)
			);
			render_inline_icon_btn(
				cx,
				t,
				qbui::icon(Lucide.CHEVRON_DOWN),
				"Next Match",
				cx.on_click(&Workspace.find_next)
			);
			cx.box({ .grow = 1 });
			render_inline_icon_btn(cx, t, qbui::icon(Lucide.X), "Close", cx.on_click(&Workspace.close_inline_bar));
		};
		if (self.replace_open) {
			Style rep_row = {
				.flex = ROW,
				.align = CENTER,
				.gap = t.space * 1.5f,
				.px = t.space * 2,
				.pb = t.space,
			};
			cx.@div(
				rep_row,
				cx.on_key("escape", &Workspace.close_inline_bar),
				cx.on_key("enter", &Workspace.replace_current)
			) {
				cx.box({ .w = 22 });
				cx.box({ .w = 13 });
				cx.view(self.replace_input);
				kit::button(cx, "Replace", cx.on_click(&Workspace.replace_current), GHOST);
				kit::button(cx, "Replace All", cx.on_click(&Workspace.replace_all), GHOST);
				cx.box({ .grow = 1 });
			};
		}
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
	self.find_state.whole_word = self.find_whole_word;
	replace_string(&self.find_state.query, query);
	self.find_cache.valid = false;
	foreach (&tab : self.tabs) tab.editor.notify(cx);
}

fn void step_find_match(Workspace* self, Cx* cx, bool forward, bool stay_on_current) @private {
	Tab* tab = self.active_tab();
	if (!tab) return;
	String query = self.find_input.get(cx)!!.text();
	if (!query.len) return;
	@pool() {
		kit::Editor* ed = tab.editor.get(cx)!!;
		String text = ed.text(tmem);
		kit::Selection s = ed.selection();
		sz low = math::min(s.anchor, s.caret);
		sz high = math::max(s.anchor, s.caret);
		sz from = forward ? (stay_on_current ? low : high) : low;
		FindMatch? m = find_match(text, query, from, self.find_case_sensitive, forward, self.find_whole_word);
		if (catch m) return;
		tab.editor.@change(cx ; kit::Editor* e) {
			e.select(m.start, m.end);
		};
	};
}

fn String single_line_selection(kit::Editor* ed) @private {
	if (!ed) return "";
	kit::Selection s = ed.selection();
	sz a = math::min(s.anchor, s.caret);
	sz b = math::max(s.anchor, s.caret);
	if (b <= a || b - a > 128) return "";
	String sel = ed.buffer.text.copy(tmem, a, b);
	if (sel.contains("\n") || sel.contains("\r")) return "";
	return sel;
}

fn bool is_word_char(char c) @private => c >= 0x80 || c.is_alnum() || c == '_';

fn bool match_at(String haystack, String needle, sz at, bool case_sensitive, bool whole_word = false) @private {
	if (whole_word) {
		if (at > 0 && is_word_char(haystack[at - 1])) return false;
		if (at + needle.len < haystack.len && is_word_char(haystack[at + needle.len])) return false;
	}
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

// shortcut: qbui gap TextRun has no overlay/merge helper, remove when qbui has it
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
