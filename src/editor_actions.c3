// Code editing actions (comment, line move/duplicate/delete/join/sort, multi-caret, indent) and editor zoom/settings helpers.
module qbed;
import qbed::syntax, qbui, qbui::entity, qbui::kit, rope, std::collections::list, std::math, std::sort;

<* Minimum and maximum editor code font size in logical pixels. *>
const float MIN_EDITOR_FONT_SIZE = 8;
const float MAX_EDITOR_FONT_SIZE = 36;

<* Return the line-comment prefix for `lang`, or `"//"` when plain text. *>
fn String line_comment_prefix(syntax::Language lang) {
	switch (lang) {
		case C3:
		case JSON: return "//";
		case TOML: return "#";
		case MARKDOWN: return ">";
		default: return "//";
	}
}

<* Strip trailing spaces and tabs from every line in `text`, returning the result allocated in `allocator`. *>
fn String trim_trailing_whitespace_text(Allocator allocator, String text, sz* trimmed_lines_out = null) {
	if (trimmed_lines_out) *trimmed_lines_out = 0;
	DString out;
	out.init(allocator, text.len);
	sz pos = 0;
	sz count = 0;
	while (pos <= text.len) {
		sz nl = pos;
		while (nl < text.len && text[nl] != '\n') nl++;
		sz end = nl;
		bool has_cr = end > pos && text[end - 1] == '\r';
		if (has_cr) end--;
		sz trimmed = end;
		while (trimmed > pos && (text[trimmed - 1] == ' ' || text[trimmed - 1] == '\t')) trimmed--;
		if (trimmed < end) count++;
		if (trimmed > pos) out.append(text[pos:trimmed - pos]);
		if (has_cr) out.append_char('\r');
		if (nl < text.len) out.append_char('\n');
		if (nl >= text.len) break;
		pos = nl + 1;
	}
	if (trimmed_lines_out) *trimmed_lines_out = count;
	String copy = out.str_view().copy(allocator);
	out.free();
	return copy;
}

<* Toggle line comments on every line touched by the active editor's primary selection. *>
fn void Workspace.toggle_comment(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	String prefix = line_comment_prefix(tab.syntax ? tab.syntax.tree.language : syntax::Language.PLAIN);
	@pool() {
		String prefix_sp = string::tformat("%s ", prefix);
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			sz[2] lines = selected_line_span(ed);
			sz start_off = r.line_start(lines[0]);
			sz end_off = line_end_offset(r, lines[1]);

			bool all_commented = true;
			bool any_non_empty = false;
			for (sz l = lines[0]; l <= lines[1]; l++) {
				String s = line_slice(r, l);
				String tr = s.trim();
				if (!tr.len) continue;
				any_non_empty = true;
				if (!tr.starts_with(prefix)) {
					all_commented = false;
					break;
				}
			}
			bool uncomment = any_non_empty && all_commented;

			DString out;
			out.tinit((end_off - start_off) + (lines[1] - lines[0] + 1) * (prefix_sp.len + 1));
			for (sz l = lines[0]; l <= lines[1]; l++) {
				if (l > lines[0]) out.append_char('\n');
				String s = line_slice(r, l);
				if (uncomment) {
					sz lead = 0;
					while (lead < s.len && (s[lead] == ' ' || s[lead] == '\t')) lead++;
					out.append(s[:lead]);
					String rest = s[lead..];
					if (rest.starts_with(prefix_sp)) {
						out.append(rest[prefix_sp.len..]);
					} else if (rest.starts_with(prefix)) {
						out.append(rest[prefix.len..]);
					} else {
						out.append(rest);
					}
				} else {
					if (!s.trim().len && any_non_empty) {
						out.append(s);
					} else {
						sz lead = 0;
						while (lead < s.len && (s[lead] == ' ' || s[lead] == '\t')) lead++;
						out.append(s[:lead]);
						out.append(prefix_sp);
						out.append(s[lead..]);
					}
				}
			}
			replace_range_undoable(ed, start_off, end_off, out.str_view(), keep_selection: lines[0] != lines[1]);
		};
	};
	lsp_on_editor_changed(self, cx, tab);
}

<* Move the lines covered by the primary selection up (`delta < 0`) or down (`delta > 0`) by one line. *>
fn void Workspace.move_lines(&self, Cx* cx, int delta) {
	if (self.pending != NONE || self.active < 0 || !delta) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	bool changed = false;
	@pool() {
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			sz total_lines = r.line_count();
			sz[2] lines = selected_line_span(ed);
			if (delta < 0 && lines[0] == 0) return;
			if (delta > 0 && lines[1] + 1 >= total_lines) return;

			kit::Selection orig = ed.selection();
			sz block_start = r.line_start(lines[0]);
			sz block_end = line_end_offset(r, lines[1]);
			String block = r.copy(tmem, block_start, block_end);

			if (delta < 0) {
				sz prev_line = lines[0] - 1;
				sz prev_start = r.line_start(prev_line);
				sz prev_end = line_end_offset(r, prev_line);
				String prev = r.copy(tmem, prev_start, prev_end);
				String joined = string::tformat("%s\n%s", block, prev);
				sz shift = prev.len + 1;
				replace_range_undoable(ed, prev_start, block_end, joined, keep_selection: false);
				ed.select(orig.anchor - shift, orig.caret - shift);
			} else {
				sz next_line = lines[1] + 1;
				sz next_start = r.line_start(next_line);
				sz next_end = line_end_offset(r, next_line);
				String next = r.copy(tmem, next_start, next_end);
				String joined = string::tformat("%s\n%s", next, block);
				sz shift = next.len + 1;
				replace_range_undoable(ed, block_start, next_end, joined, keep_selection: false);
				ed.select(orig.anchor + shift, orig.caret + shift);
			}
			changed = true;
		};
	};
	if (changed) lsp_on_editor_changed(self, cx, tab);
}

<* Duplicate the lines covered by the primary selection directly below them. *>
fn void Workspace.duplicate_line(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	@pool() {
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			sz[2] lines = selected_line_span(ed);
			sz start_off = r.line_start(lines[0]);
			sz end_off = line_end_offset(r, lines[1]);
			String block = r.copy(tmem, start_off, end_off);
			String inserted = string::tformat("\n%s", block);
			kit::Selection orig = ed.selection();
			replace_range_undoable(ed, end_off, end_off, inserted, keep_selection: false);
			sz shift = block.len + 1;
			ed.select(orig.anchor + shift, orig.caret + shift);
		};
	};
	lsp_on_editor_changed(self, cx, tab);
}

<*
 Select the word under the primary caret when empty, or add a multi-caret selection at the next matching occurrence.
*>
fn void Workspace.select_next_occurrence(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	@pool() {
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			kit::Selection p = ed.selection();
			sz low = math::min(p.anchor, p.caret);
			sz high = math::max(p.anchor, p.caret);
			if (low == high) {
				sz a = low;
				sz b = low;
				while (a > 0 && is_word_char(r.byte_at(a - 1))) a--;
				while (b < r.len() && is_word_char(r.byte_at(b))) b++;
				if (b > a) ed.select(a, b);
				return;
			}
			String needle = r.copy(tmem, low, high);
			if (!needle.len) return;
			String text = ed.text(tmem);
			sz search_from = high;
			for (sz tries = 0; tries <= ed.selections.len(); tries++) {
				FindMatch? m = find_match(text, needle, search_from, case_sensitive: true, forward: true);
				if (catch m) return;
				if (!has_selection_range(ed, m.start, m.end)) {
					ed.selections.push({ m.start, m.end });
					ed.primary = ed.selections.len() - 1;
					ed.reveal_caret();
					return;
				}
				search_from = m.end;
			}
		};
	};
}

<* Indent (`outdent == false`) or outdent (`outdent == true`) every line covered by the primary selection. *>
fn void Workspace.indent_lines(&self, Cx* cx, bool outdent) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	sz tab_w = self.settings ? self.settings.editor.tab_width : 4;
	bool use_spaces = self.settings ? self.settings.editor.insert_spaces : false;
	bool changed = false;
	@pool() {
		DString unit;
		unit.tinit();
		if (use_spaces) {
			unit.append_char_repeat(' ', tab_w);
		} else {
			unit.append_char('\t');
		}
		String indent_str = unit.str_view();

		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			sz[2] lines = selected_line_span(ed);
			sz start_off = r.line_start(lines[0]);
			sz end_off = line_end_offset(r, lines[1]);
			DString out;
			out.tinit((end_off - start_off) + (lines[1] - lines[0] + 1) * indent_str.len);
			for (sz l = lines[0]; l <= lines[1]; l++) {
				if (l > lines[0]) out.append_char('\n');
				String s = line_slice(r, l);
				if (!outdent) {
					out.append(indent_str);
					out.append(s);
					changed = true;
				} else if (s.len && s[0] == '\t') {
					out.append(s[1..]);
					changed = true;
				} else {
					sz remove = 0;
					while (remove < tab_w && remove < s.len && s[remove] == ' ') remove++;
					if (remove > 0) changed = true;
					out.append(s[remove..]);
				}
			}
			if (changed) replace_range_undoable(ed, start_off, end_off, out.str_view(), keep_selection: true);
		};
	};
	if (changed) lsp_on_editor_changed(self, cx, tab);
}

<* Remove trailing spaces and tabs from every line in the active editor as a single undoable edit. *>
fn void Workspace.trim_trailing_whitespace(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	sz count = 0;
	@pool() {
		kit::Editor* ed = tab.editor.get(cx)!!;
		String cleaned = trim_trailing_whitespace_text(tmem, ed.text(tmem), &count);
		if (!count) {
			self.set_status("No trailing whitespace");
			return;
		}
		tab.editor.@change(cx ; kit::Editor* e) {
			sz old_caret = e.caret();
			replace_range_undoable(e, 0, e.buffer.text.len(), cleaned, keep_selection: false);
			sz clamped = math::min(old_caret, e.buffer.text.len());
			e.select(clamped, clamped);
		};
	};
	lsp_on_editor_changed(self, cx, tab);
	@pool() {
		self.set_status(string::tformat("Trimmed trailing whitespace on %d %s", count, count == 1 ? "line" : "lines"));
	};
}

<* Delete the active line (or every line spanned by the primary selection) in one undoable edit. *>
fn void Workspace.delete_lines(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	tab.editor.@change(cx ; kit::Editor* e) {
		rope::Rope* r = &e.buffer.text;
		if (!r.len()) return;
		sz[2] span = selected_line_span(e);
		sz first = span[0];
		sz last = span[1];
		sz line_count = r.line_count();
		sz from = r.line_start(first);
		sz to = last + 1 < line_count ? r.line_start(last + 1) : r.len();
		if (last + 1 >= line_count && first > 0) from--;
		replace_range_undoable(e, from, to, "", keep_selection: false);
		sz target_line = math::min(first, e.buffer.text.line_count() - 1);
		sz next_caret = math::min(e.buffer.text.line_start(target_line), e.buffer.text.len());
		e.select(next_caret, next_caret);
	};
	lsp_on_editor_changed(self, cx, tab);
}

<*
 Join the current line with the next line (or join all lines spanned by a multi-line selection) in one undoable edit.
*>
fn void Workspace.join_lines(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	tab.editor.@change(cx ; kit::Editor* e) {
		rope::Rope* r = &e.buffer.text;
		sz[2] span = selected_line_span(e);
		sz first = span[0];
		sz last = span[1];
		if (first == last && last + 1 < r.line_count()) last++;
		if (first >= last) return;
		@pool() {
			DString joined;
			joined.tinit();
			for (sz ln = first; ln <= last; ln++) {
				String s = line_slice(r, ln);
				if (s.len && s[^1] == '\r') s = s[..^2];
				if (ln == first) {
					sz end = s.len;
					while (end > 0 && (s[end - 1] == ' ' || s[end - 1] == '\t')) end--;
					joined.append_string(s[:end]);
				} else {
					sz start = 0;
					while (start < s.len && (s[start] == ' ' || s[start] == '\t')) start++;
					sz end = s.len;
					while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t')) end--;
					if (end > start) {
						if (joined.len() > 0) joined.append_char(' ');
						joined.append_string(s[start..end - 1]);
					}
				}
			}
			sz from = r.line_start(first);
			sz to = line_end_offset(r, last);
			replace_range_undoable(e, from, to, joined.str_view(), keep_selection: false);
		};
	};
	lsp_on_editor_changed(self, cx, tab);
}

fn int compare_lines_ci(String a, String b) @private {
	sz n = math::min(a.len, b.len);
	for (sz i = 0; i < n; i++) {
		char ca = a[i];
		char cb = b[i];
		if (ca >= 'A' && ca <= 'Z') ca += 32;
		if (cb >= 'A' && cb <= 'Z') cb += 32;
		if (ca != cb) return ca < cb ? -1 : 1;
	}
	if (a.len != b.len) return a.len < b.len ? -1 : 1;
	for (sz i = 0; i < n; i++) {
		if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
	}
	return 0;
}

<* Sort selected lines (or the whole buffer when no multi-line selection exists) ascending or descending. *>
fn void Workspace.sort_lines(&self, Cx* cx, bool descending) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	sz sorted_count = 0;
	tab.editor.@change(cx ; kit::Editor* e) {
		rope::Rope* r = &e.buffer.text;
		sz total_lines = r.line_count();
		if (total_lines <= 1) return;
		sz[2] span = selected_line_span(e);
		sz first = span[0];
		sz last = span[1];
		bool whole_file = first == last;
		if (whole_file) {
			first = 0;
			last = total_lines - 1;
			// Keep a trailing newline's empty final line outside the sort range.
			if (last > 0 && r.len() > 0 && r.byte_at(r.len() - 1) == '\n') last--;
		}
		if (last <= first) return;
		@pool() {
			List{String} lines;
			lines.tinit(last - first + 1);
			for (sz ln = first; ln <= last; ln++) lines.push(line_slice(r, ln));
			if (descending) {
				sort::quicksort(&lines, fn int (String a, String b) => compare_lines_ci(b, a));
			} else {
				sort::quicksort(&lines, fn int (String a, String b) => compare_lines_ci(a, b));
			}
			DString out;
			out.tinit();
			foreach (i, s : lines) {
				if (i > 0) out.append_char('\n');
				out.append_string(s);
			}
			sz from = r.line_start(first);
			sz to = line_end_offset(r, last);
			replace_range_undoable(e, from, to, out.str_view(), keep_selection: !whole_file);
			sorted_count = lines.len();
		};
	};
	if (sorted_count > 0) {
		lsp_on_editor_changed(self, cx, tab);
		@pool() {
			self.set_status(string::tformat("Sorted %d lines", sorted_count));
		};
	}
}

<* Detect whether `r` uses CRLF (`\r\n`) line endings by inspecting the first newline within 64 KiB. *>
fn bool buffer_has_crlf(rope::Rope* r) {
	if (!r || !r.len()) return false;
	sz limit = math::min(r.len(), (sz)(64 * 1024));
	@pool() {
		String prefix = r.copy(tmem, 0, limit);
		for (sz i = 0; i < prefix.len; i++) {
			if (prefix[i] == '\n') return i > 0 && prefix[i - 1] == '\r';
		}
	};
	return false;
}

<* Return a copy of `text` with all line endings normalized to CRLF (`to_crlf`) or LF. *>
fn String convert_line_endings_text(Allocator allocator, String text, bool to_crlf) {
	DString out;
	out.init(allocator, text.len + (to_crlf ? 32 : 0));
	for (sz i = 0; i < text.len; i++) {
		char c = text[i];
		if (c == '\r') {
			if (i + 1 < text.len && text[i + 1] == '\n') i++;
			out.append_string(to_crlf ? "\r\n" : "\n");
		} else if (c == '\n') {
			out.append_string(to_crlf ? "\r\n" : "\n");
		} else {
			out.append_char(c);
		}
	}
	return out.str_view();
}

<* Toggle the active buffer's line endings between LF and CRLF in one undoable edit. *>
fn void Workspace.toggle_line_endings(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	bool to_crlf = false;
	@pool() {
		kit::Editor* ed = tab.editor.get(cx)!!;
		to_crlf = !buffer_has_crlf(&ed.buffer.text);
		String converted = convert_line_endings_text(tmem, ed.text(tmem), to_crlf);
		tab.editor.@change(cx ; kit::Editor* e) {
			sz old_caret = e.caret();
			replace_range_undoable(e, 0, e.buffer.text.len(), converted, keep_selection: false);
			sz clamped = math::min(old_caret, e.buffer.text.len());
			e.select(clamped, clamped);
		};
	};
	lsp_on_editor_changed(self, cx, tab);
	self.set_status(to_crlf ? "Converted line endings to CRLF" : "Converted line endings to LF");
}

<* Byte and line span of the primary selection for status bar display. *>
struct SelectionStats {
	sz bytes;
	sz lines;
}

<* Compute byte and line counts of the primary selection in `ed`, or zeros when collapsed. *>
fn SelectionStats selection_stats(kit::Editor* ed) {
	if (!ed || !ed.selections.len()) return { };
	kit::Selection sel = ed.selection();
	sz lo = math::min(sel.anchor, sel.caret);
	sz hi = math::max(sel.anchor, sel.caret);
	if (hi <= lo) return { };
	sz first_line = ed.buffer.text.line_of(lo);
	sz last_line = ed.buffer.text.line_of(hi > lo ? hi - 1 : lo);
	return { .bytes = hi - lo, .lines = last_line - first_line + 1 };
}

<* Cycle whitespace visualization (`Off` -> `Tabs & Trailing` -> `All Whitespace` -> `Off`). *>
fn void Workspace.cycle_whitespace(&self, Cx* cx) {
	if (!self.settings) return;
	WhitespaceMode next = WhitespaceMode.NONE;
	switch (self.settings.editor.show_whitespace) {
		case NONE: next = TABS;
		case TABS: next = ALL;
		case ALL: next = NONE;
	}
	self.set_whitespace_mode(cx, next);
}

<* Set whitespace visualization mode live across open editors. *>
fn void Workspace.set_whitespace_mode(&self, Cx* cx, WhitespaceMode mode) {
	if (!self.settings) return;
	self.settings.editor.show_whitespace = mode;
	apply_editor_config_to_tabs(self, cx);
	@pool() {
		self.set_status(string::tformat("Whitespace: %s", mode.label));
	};
}

<* Change editor code font size by `delta` logical pixels (clamped to `MIN..MAX_EDITOR_FONT_SIZE`). *>
fn void Workspace.zoom_editor(&self, Cx* cx, float delta) {
	if (!self.settings) return;
	float next = math::clamp(self.settings.editor.font_size + delta, MIN_EDITOR_FONT_SIZE, MAX_EDITOR_FONT_SIZE);
	self.settings.editor.font_size = next;
	apply_editor_config_to_tabs(self, cx);
	@pool() {
		self.set_status(string::tformat("Font size: %.0fpx", next));
	};
}

<* Reset editor code font size back to `EDITOR_FONT_SIZE`. *>
fn void Workspace.reset_zoom(&self, Cx* cx) {
	if (!self.settings) return;
	self.settings.editor.font_size = EDITOR_FONT_SIZE;
	apply_editor_config_to_tabs(self, cx);
	@pool() {
		self.set_status(string::tformat("Font size: %.0fpx", EDITOR_FONT_SIZE));
	};
}

<* Update editor tab width live across open editors and the monospace font's tab stop. *>
fn void Workspace.set_tab_width(&self, Cx* cx, sz width) {
	if (!self.settings || width < 1 || width > 16) return;
	self.settings.editor.tab_width = width;
	apply_editor_config_to_tabs(self, cx);
	@pool() {
		self.set_status(string::tformat("Tab width: %d", width));
	};
}

<* Toggle `insert_spaces` in the active editor config and live `hard_tabs` across open editors. *>
fn void Workspace.toggle_insert_spaces(&self, Cx* cx) {
	if (!self.settings) return;
	self.settings.editor.insert_spaces = !self.settings.editor.insert_spaces;
	apply_editor_config_to_tabs(self, cx);
	self.set_status(self.settings.editor.insert_spaces ? "Indent: Spaces" : "Indent: Tabs");
}

<* Insert a new indented line directly below the primary caret's line and move the caret there. *>
fn void Workspace.insert_line_below(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	@pool() {
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			sz line = r.line_of(ed.caret());
			sz start = r.line_start(line);
			sz eol = line_end_offset(r, line);
			bool crlf = buffer_has_crlf(r);
			String indent = leading_indent(r, line);
			sz insert_at = eol;
			if (eol > start && r.byte_at(eol - 1) == '\r') insert_at = eol - 1;
			String text = string::tformat("%s%s", crlf ? "\r\n" : "\n", indent);
			replace_range_undoable(ed, insert_at, insert_at, text, keep_selection: false);
		};
	};
	lsp_on_editor_changed(self, cx, tab);
}

<* Insert a new indented line directly above the primary caret's line and move the caret there. *>
fn void Workspace.insert_line_above(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	@pool() {
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			sz line = r.line_of(ed.caret());
			sz start = r.line_start(line);
			bool crlf = buffer_has_crlf(r);
			String indent = leading_indent(r, line);
			String text = string::tformat("%s%s", indent, crlf ? "\r\n" : "\n");
			replace_range_undoable(ed, start, start, text, keep_selection: false);
			ed.select(start + indent.len, start + indent.len);
		};
	};
	lsp_on_editor_changed(self, cx, tab);
}

<* Transform the active selection (or word under caret when collapsed) to uppercase or lowercase. *>
fn void Workspace.transform_case(&self, Cx* cx, bool uppercase) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	bool changed = false;
	@pool() {
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			kit::Selection sel = ed.selection();
			sz lo = math::min(sel.anchor, sel.caret);
			sz hi = math::max(sel.anchor, sel.caret);
			bool had_sel = hi > lo;
			if (!had_sel) {
				sz a = lo;
				sz b = lo;
				while (a > 0 && is_word_char(r.byte_at(a - 1))) a--;
				while (b < r.len() && is_word_char(r.byte_at(b))) b++;
				lo = a;
				hi = b;
			}
			if (hi <= lo) return;
			String raw = r.copy(tmem, lo, hi);
			String converted = uppercase ? raw.to_upper_tcopy() : raw.to_lower_tcopy();
			if (converted == raw) return;
			replace_range_undoable(ed, lo, hi, converted, keep_selection: had_sel);
			changed = true;
		};
	};
	if (changed) lsp_on_editor_changed(self, cx, tab);
}

<* Toggle `show_indent_guides` in the active editor config and live across open editors. *>
fn void Workspace.toggle_indent_guides(&self, Cx* cx) {
	if (!self.settings) return;
	self.settings.editor.show_indent_guides = !self.settings.editor.show_indent_guides;
	apply_editor_config_to_tabs(self, cx);
	self.set_status(self.settings.editor.show_indent_guides ? "Indent Guides: On" : "Indent Guides: Off");
}

<* Toggle `format_on_save` in the active editor config. *>
fn void Workspace.toggle_format_on_save(&self, Cx* cx) {
	if (!self.settings) return;
	self.settings.editor.format_on_save = !self.settings.editor.format_on_save;
	self.set_status(self.settings.editor.format_on_save ? "Format on Save: On" : "Format on Save: Off");
}

fn void apply_editor_config_to_tabs(Workspace* self, Cx* cx) @private {
	if (!self.settings) return;
	EditorConfig* cfg = &self.settings.editor;
	self.wrap = cfg.wrap;
	if (self.font) cx.set_tab_stop(self.font, (float)cfg.tab_width);
	foreach (&tab : self.tabs) {
		tab.editor.@change(cx ; kit::Editor* ed) {
			ed.font = self.font;
			ed.font_size = cfg.font_size;
			ed.tab_width = cfg.tab_width;
			ed.hard_tabs = !cfg.insert_spaces;
			ed.show_whitespace = cfg.show_whitespace.to_marks();
			ed.show_indent_guides = cfg.show_indent_guides;
			ed.auto_indent = true;
			ed.wrap = cfg.wrap;
		};
	}
}

fn sz[2] selected_line_span(kit::Editor* ed) @private {
	rope::Rope* r = &ed.buffer.text;
	kit::Selection s = ed.selection();
	sz low = math::min(s.anchor, s.caret);
	sz high = math::max(s.anchor, s.caret);
	sz first = r.line_of(low);
	sz last = r.line_of(high);
	if (high > low && last > first && high == r.line_start(last)) last--;
	return { first, last };
}

fn sz line_end_offset(rope::Rope* r, sz line) @private {
	return line + 1 < r.line_count() ? r.line_start(line + 1) - 1 : r.len();
}

fn String line_slice(rope::Rope* r, sz line) @private {
	return r.copy(tmem, r.line_start(line), line_end_offset(r, line));
}

fn String leading_indent(rope::Rope* r, sz line) @private {
	sz start = r.line_start(line);
	sz end = line_end_offset(r, line);
	sz i = start;
	while (i < end) {
		char c = r.byte_at(i);
		if (c != ' ' && c != '\t') break;
		i++;
	}
	return i > start ? r.copy(tmem, start, i) : "";
}

fn bool has_selection_range(kit::Editor* ed, sz start, sz end) @private {
	foreach (s : ed.selections) {
		sz lo = math::min(s.anchor, s.caret);
		sz hi = math::max(s.anchor, s.caret);
		if (lo == start && hi == end) return true;
	}
	return false;
}

fn void replace_range_undoable(kit::Editor* ed, sz from, sz to, String replacement, bool keep_selection) @private {
	ed.begin_edit();
	ed.selections.clear();
	ed.selections.push({ from, to });
	ed.primary = 0;
	ed.insert(replacement);
	if (keep_selection) {
		ed.select(from, from + replacement.len);
	} else {
		ed.select(from + replacement.len, from + replacement.len);
	}
}
