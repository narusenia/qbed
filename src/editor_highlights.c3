// Bracket matching, jump-to-matching-bracket, and selection occurrence highlights for the code editor.
module qbed;
import qbui, qbui::kit, rope, std::collections::list, std::math;

<* Maximum byte distance scanned around the caret when locating a matching bracket. *>
const sz MAX_BRACKET_SCAN_BYTES = 32 * 1024;

<* Maximum byte length of a single-line selection highlighted across visible lines. *>
const sz MAX_SELECTION_HIGHLIGHT_LEN = 80;

<* Result of matching the bracket touching an editor caret. *>
struct BracketMatch {
	bool found; // true when a bracket touches the caret outside strings/comments
	bool matched; // true when its opening/closing partner was found inside the scan window
	sz open_offset; // byte offset of the bracket touched by the caret
	sz match_offset; // byte offset of the partner bracket (valid when `matched`)
	sz open_line; // 0-based line index of `open_offset`
	sz open_col; // byte column within `open_line`
	sz match_line; // 0-based line index of `match_offset`
	sz match_col; // byte column within `match_line`
}

<* Cached bracket match state stored on `TabSyntax` so highlighting 40+ lines only scans once per caret move. *>
struct BracketCache {
	bool valid;
	ulong revision;
	sz caret;
	BracketMatch result;
}

struct OpenBracket @private {
	char ch;
	sz offset;
}

fn bool is_open_bracket(char c) @private => c == '(' || c == '[' || c == '{';

fn bool is_close_bracket(char c) @private => c == ')' || c == ']' || c == '}';

fn bool is_bracket_char(char c) @private => is_open_bracket(c) || is_close_bracket(c);

fn char matching_closer(char open) @private {
	switch (open) {
		case '(': return ')';
		case '[': return ']';
		case '{': return '}';
		default: return 0;
	}
}

<*
 Locate the bracket touching `caret` (preferring the character at `caret`, then `caret - 1`) and its partner bracket
 in `text`, skipping string literals (`"..."`, `'...'`, `` `...` ``), line comments (`//`), and nested block comments
 (`/* ... */`) within `MAX_BRACKET_SCAN_BYTES` of the caret.
*>
fn BracketMatch find_matching_bracket(rope::Rope* text, sz caret) {
	if (!text) return { };
	sz total = text.len();
	if (total == 0) return { };
	sz pos = -1;
	if (caret < total && is_bracket_char(text.byte_at(caret))) {
		pos = caret;
	} else if (caret > 0 && caret <= total && is_bracket_char(text.byte_at(caret - 1))) {
		pos = caret - 1;
	}
	if (pos < 0) return { };

	sz win_start = pos > MAX_BRACKET_SCAN_BYTES ? pos - MAX_BRACKET_SCAN_BYTES : 0;
	if (win_start > 0) {
		sz start_line = text.line_of(win_start);
		win_start = text.line_start(start_line);
	}
	sz win_end = math::min(total, pos + MAX_BRACKET_SCAN_BYTES);

	BracketMatch out;
	@pool() {
		String slice = text.copy(tmem, win_start, win_end);
		sz target_rel = pos - win_start;
		bool target_seen = false;
		sz matched_offset = -1;

		List{OpenBracket} stack;
		stack.tinit(32);

		sz i = 0;
		sz block_depth = 0;
		bool in_line_comment = false;
		char quote = 0;

		while (i < slice.len) {
			char c = slice[i];
			char next = i + 1 < slice.len ? slice[i + 1] : 0;

			if (in_line_comment) {
				if (c == '\n') in_line_comment = false;
				i++;
				continue;
			}
			if (block_depth > 0) {
				if (c == '/' && next == '*') {
					block_depth++;
					i += 2;
					continue;
				}
				if (c == '*' && next == '/') {
					block_depth--;
					i += 2;
					continue;
				}
				i++;
				continue;
			}
			if (quote != 0) {
				if (quote != '`' && c == '\\' && i + 1 < slice.len) {
					i += 2;
					continue;
				}
				if (c == quote) quote = 0;
				i++;
				continue;
			}

			if (c == '/' && next == '/') {
				in_line_comment = true;
				i += 2;
				continue;
			}
			if (c == '/' && next == '*') {
				block_depth = 1;
				i += 2;
				continue;
			}
			if (c == '"' || c == '\'' || c == '`') {
				quote = c;
				i++;
				continue;
			}

			if (i == target_rel) target_seen = true;

			if (is_open_bracket(c)) {
				stack.push({ .ch = c, .offset = win_start + i });
			} else if (is_close_bracket(c)) {
				sz abs_off = win_start + i;
				if (stack.len() > 0 && matching_closer(stack[^1].ch) == c) {
					OpenBracket top = stack.pop()!!;
					if (top.offset == pos) {
						matched_offset = abs_off;
						break;
					}
					if (abs_off == pos) {
						matched_offset = top.offset;
						break;
					}
				} else if (abs_off == pos) {
					// Mismatched or unmatched closer right at target.
					break;
				}
			}
			i++;
		}

		if (!target_seen) return { };
		out.found = true;
		out.open_offset = pos;
		out.open_line = text.line_of(pos);
		out.open_col = pos - text.line_start(out.open_line);
		if (matched_offset >= 0) {
			out.matched = true;
			out.match_offset = matched_offset;
			out.match_line = text.line_of(matched_offset);
			out.match_col = matched_offset - text.line_start(out.match_line);
		}
	};
	return out;
}

<* Overlay matching-bracket (or unmatched-bracket) highlight runs on `row`. *>
fn void overlay_bracket_runs(TabSyntax* state, Theme* theme, sz row, String line, List{TextRun}* runs) @private {
	// shortcut: qbui gap kit::Editor.highlight does not pass Editor*, remove when qbui has it
	if (!state || !state.editor || !state.buffer || !line.len) return;
	kit::Editor* ed = state.editor;
	if (ed.selections.len() != 1) return;
	kit::Selection sel = ed.selection();
	if (sel.anchor != sel.caret) return;

	sz caret = sel.caret;
	if (!state.brackets.valid || state.brackets.revision != ed.revision || state.brackets.caret != caret) {
		state.brackets = {
			.valid = true,
			.revision = ed.revision,
			.caret = caret,
			.result = find_matching_bracket(&state.buffer.text, caret),
		};
	}

	BracketMatch m = state.brackets.result;
	if (!m.found) return;

	if (m.matched) {
		Color bg = theme.primary.alpha(55);
		Color ul = theme.primary;
		if (row == m.open_line && m.open_col < line.len) {
			overlay_highlight_span(runs, m.open_col, m.open_col + 1, bg, underline: true, underline_color: ul);
		}
		if (row == m.match_line && m.match_col < line.len) {
			overlay_highlight_span(runs, m.match_col, m.match_col + 1, bg, underline: true, underline_color: ul);
		}
	} else if (row == m.open_line && m.open_col < line.len) {
		overlay_highlight_span(
			runs,
			m.open_col,
			m.open_col + 1,
			theme.danger.alpha(65),
			underline: true,
			underline_color: theme.danger
		);
	}
}

<*
 When the active editor has a single-line non-whitespace selection (2..80 bytes) and the Find bar is closed,
 softly tint all other exact occurrences of the selected text on `row`.
*>
fn void overlay_selection_occurrence_runs(
	TabSyntax* state,
	Theme* theme,
	sz row,
	String line,
	List{TextRun}* runs
) @private {
	// shortcut: qbui gap kit::Editor.highlight does not pass Editor*, remove when qbui has it
	if (!state || !state.editor || !state.buffer || !line.len) return;
	if (state.find && state.find.active) return;
	kit::Editor* ed = state.editor;
	if (ed.selections.len() != 1) return;
	kit::Selection sel = ed.selection();
	sz sel_a = math::min(sel.anchor, sel.caret);
	sz sel_b = math::max(sel.anchor, sel.caret);
	sz sel_len = sel_b - sel_a;
	if (sel_len < 2 || sel_len > MAX_SELECTION_HIGHLIGHT_LEN) return;

	sz sel_line = state.buffer.text.line_of(sel_a);
	if (state.buffer.text.line_of(sel_b > sel_a ? sel_b - 1 : sel_a) != sel_line) return;

	@pool() {
		String needle = state.buffer.text.copy(tmem, sel_a, sel_b);
		if (!is_highlightable_selection(needle)) return;
		sz line_base = state.buffer.text.line_start(row);
		Color bg = theme.primary.alpha(38);
		sz cursor = 0;
		while (cursor + needle.len <= line.len) {
			if (try rel = line[cursor..].index_of(needle)) {
				sz hit_start = cursor + rel;
				sz hit_end = hit_start + needle.len;
				sz abs_start = line_base + hit_start;
				if (abs_start != sel_a) {
					overlay_highlight_span(runs, hit_start, hit_end, bg, underline: false);
				}
				cursor = hit_end;
			} else {
				break;
			}
		}
	};
}

fn bool is_highlightable_selection(String s) @private {
	if (s.len < 2 || s.len > MAX_SELECTION_HIGHLIGHT_LEN) return false;
	bool has_non_ws = false;
	foreach (c : s) {
		if (c == '\n' || c == '\r') return false;
		if (c != ' ' && c != '\t') has_non_ws = true;
	}
	return has_non_ws;
}

// shortcut: qbui gap TextRun has no overlay/merge helper, remove when qbui has it
fn void overlay_highlight_span(
	List{TextRun}* runs,
	sz start,
	sz end,
	Color bg,
	bool underline,
	Color underline_color = { }
) @private {
	if (end <= start) return;
	List{TextRun} merged;
	merged.tinit(runs.len() + 4);
	sz cursor = start;
	foreach (run : *runs) {
		if (run.end <= start || run.start >= end) {
			if (cursor < end && run.start >= end) {
				merged.push(
					{
						.start = cursor,
						.end = end,
						.background = bg,
						.underline = underline,
						.underline_color = underline_color,
					}
				);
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
			merged.push(
				{
					.start = cursor,
					.end = ov_start,
					.background = bg,
					.underline = underline,
					.underline_color = underline_color,
				}
			);
		}
		TextRun mid = run;
		mid.start = ov_start;
		mid.end = ov_end;
		if (!mid.background.a) mid.background = bg;
		if (underline && !mid.wavy) {
			mid.underline = true;
			if (!mid.underline_color.a) mid.underline_color = underline_color;
		}
		merged.push(mid);
		cursor = ov_end;
		if (run.end > end) {
			TextRun after = run;
			after.start = end;
			merged.push(after);
		}
	}
	if (cursor < end) {
		merged.push(
			{
				.start = cursor,
				.end = end,
				.background = bg,
				.underline = underline,
				.underline_color = underline_color,
			}
		);
	}
	runs.clear();
	foreach (r : merged) runs.push(r);
}

<* Jump the active editor's caret to the matching partner of the bracket touching the caret. *>
fn void Workspace.jump_to_matching_bracket(&self, Cx* cx) {
	Tab* tab = self.active_tab();
	if (!tab) return;
	kit::Editor* ed = tab.editor.get(cx)!!;
	BracketMatch m = find_matching_bracket(&ed.buffer.text, ed.caret());
	if (!m.found) {
		self.set_status("No bracket at caret");
		return;
	}
	if (!m.matched) {
		self.set_status("No matching bracket", is_error: true);
		return;
	}
	record_nav_point(self, cx);
	tab.editor.@change(cx ; kit::Editor* e) {
		e.set_caret(m.match_offset);
		e.reveal_caret();
	};
	self.set_status("");
	cx.focus(tab.editor);
}
