// LSP refactoring and call-site helpers: multi-file WorkspaceEdit applier, Rename Symbol (F2),
// Quick Fix / Code Actions (Cmd/Ctrl+.), and Signature Help (Cmd/Ctrl+Shift+Space).
module qbed;
import qbui::kit::lsp, qbed::logging, qbui, qbui::entity, qbui::kit, qbui::kit::headless, rope, std::collections::list, std::io::file, std::math, std::sort;

<* Summary of applying an LSP workspace edit batch across open tabs and files on disk. *>
struct WorkspaceEditResult {
	sz edits;
	sz files;
	sz failed_files;
}

struct ResolvedTextEdit @private {
	sz start;
	sz end;
	sz order;
	String new_text;
}

<* Free all owned code actions in `actions` and clear the list. *>
fn void clear_code_actions(List{lsp::CodeAction}* actions) {
	foreach (&a : *actions) a.free(mem);
	actions.clear();
}

<* Return a deep copy of `src` allocated in `allocator`. *>
fn lsp::CodeAction clone_code_action(Allocator allocator, lsp::CodeAction* src) {
	lsp::CodeAction dst = {
		.title = src.title.len ? src.title.copy(allocator) : (String) { },
		.kind = src.kind.len ? src.kind.copy(allocator) : (String) { },
		.preferred = src.preferred,
	};
	dst.edits.init(allocator, src.edits.len());
	foreach (&e : src.edits) {
		dst.edits.push(
			{
				.uri = e.uri.len ? e.uri.copy(allocator) : (String) { },
				.range = e.range,
				.new_text = e.new_text.len ? e.new_text.copy(allocator) : (String) { },
			}
		);
	}
	return dst;
}

<* Return a deep copy of `src` allocated in `allocator`. *>
fn lsp::SignatureHelp clone_signature_help(Allocator allocator, lsp::SignatureHelp* src) {
	lsp::SignatureHelp dst = {
		.active_signature = src.active_signature,
		.active_parameter = src.active_parameter,
	};
	dst.signatures.init(allocator, src.signatures.len());
	foreach (&sig : src.signatures) {
		lsp::Signature copy = {
			.label = sig.label.len ? sig.label.copy(allocator) : (String) { },
			.documentation = sig.documentation.len ? sig.documentation.copy(allocator) : (String) { },
		};
		copy.parameters.init(allocator, sig.parameters.len());
		foreach (p : sig.parameters) {
			copy.parameters.push(p.len ? p.copy(allocator) : (String) { });
		}
		dst.signatures.push(copy);
	}
	return dst;
}

<*
 Apply LSP `edits` (all targeting the same document) to `src` in reverse offset order and return the resulting string
 allocated in `allocator`.
*>
fn String apply_text_edits_to_string(Allocator allocator, String src, lsp::TextEdit[] edits) {
	if (!edits.len) return src.copy(allocator);
	@pool() {
		rope::Rope r = rope::rope(tmem, src);
		List{ResolvedTextEdit} resolved;
		resolved.tinit(edits.len);
		resolve_and_sort_edits(&r, edits, &resolved);

		sz limit = r.len();
		foreach (&e : resolved) {
			sz from = math::clamp(e.start, (sz)0, limit);
			sz to = math::clamp(e.end, from, limit);
			if (to > from) r.remove(from, to);
			if (e.new_text.len) r.insert(from, e.new_text);
			limit = from;
		}
		return r.to_string(allocator);
	};
}

<*
 Apply LSP `edits` (all targeting `ed`'s buffer) in reverse offset order as a single undoable edit group. Returns the
 number of edits applied.
*>
fn sz apply_text_edits_to_editor(kit::Editor* ed, lsp::TextEdit[] edits) {
	if (!ed || !edits.len) return 0;
	sz applied = 0;
	@pool() {
		List{ResolvedTextEdit} resolved;
		resolved.tinit(edits.len);
		resolve_and_sort_edits(&ed.buffer.text, edits, &resolved);
		if (!resolved.len()) return 0;

		sz prev_caret = ed.caret();
		sz before_done = ed.buffer.done.len();
		ed.begin_edit();

		sz limit = ed.buffer.text.len();
		foreach (&e : resolved) {
			sz from = math::clamp(e.start, (sz)0, limit);
			sz to = math::clamp(e.end, from, limit);
			ed.selections.clear();
			ed.selections.push({ from, to });
			ed.primary = 0;
			ed.insert(e.new_text);
			applied++;
			limit = from;
		}
		if (ed.buffer.done.len() == before_done) {
			if (ed.undo_carets.len()) alloc::free(ed.allocator, ed.undo_carets.pop()!!.ptr);
		}
		ed.buffer.checkpoint();
		sz clamped_caret = math::clamp(prev_caret, (sz)0, ed.buffer.text.len());
		ed.select(clamped_caret, clamped_caret);
	};
	return applied;
}

<*
 Apply a batch of multi-file LSP `TextEdit`s to open tabs (undoably, in memory) and closed files on disk.
*>
fn WorkspaceEditResult apply_lsp_text_edits(Workspace* self, Cx* cx, lsp::TextEdit[] edits) {
	WorkspaceEditResult res;
	if (!edits.len) return res;

	@pool() {
		List{String} keys;
		List{String} paths;
		keys.tinit();
		paths.tinit();

		foreach (&e : edits) {
			if (!e.uri.len) continue;
			String fs_path = lsp::uri_to_path(tmem, e.uri);
			if (!fs_path.len) continue;
			String key = canonical_file_key(tmem, fs_path);
			if (!key.len) continue;
			bool seen = false;
			foreach (k : keys) {
				if (k == key) {
					seen = true;
					break;
				}
			}
			if (!seen) {
				keys.push(key);
				paths.push(fs_path);
			}
		}

		foreach (fi, key : keys) {
			String fs_path = paths[fi];
			List{lsp::TextEdit} group;
			group.tinit();
			foreach (&e : edits) {
				if (!e.uri.len) continue;
				String p = lsp::uri_to_path(tmem, e.uri);
				if (canonical_file_key(tmem, p) == key) group.push(*e);
			}
			if (!group.len()) continue;

			sz tab_idx = find_tab_by_canonical_path(self, fs_path);
			if (tab_idx >= 0) {
				Tab* tab = &self.tabs[tab_idx];
				sz count = 0;
				tab.editor.@change(cx ; kit::Editor* ed) {
					count = apply_text_edits_to_editor(ed, group.array_view());
				};
				if (count > 0) {
					res.edits += count;
					res.files++;
					lsp_on_editor_changed(self, cx, tab);
				}
			} else {
				char[]? raw = file::load_temp(fs_path);
				if (catch err = raw) {
					logging::warn("cannot read %s for LSP edit: %s", fs_path, err);
					res.failed_files++;
					continue;
				}
				String updated = apply_text_edits_to_string(tmem, (String)raw, group.array_view());
				if (catch err = file::save(fs_path, updated)) {
					logging::warn("cannot write %s for LSP edit: %s", fs_path, err);
					res.failed_files++;
					continue;
				}
				res.edits += group.len();
				res.files++;
			}
		}
	};

	if (res.files > 0) schedule_git_refresh(self, cx);
	return res;
}

<* Open the inline Rename Symbol bar seeded with the identifier under the active editor's caret. *>
fn void Workspace.open_rename_symbol(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) {
		self.set_status("Rename Symbol requires a saved .c3 file");
		return;
	}
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) {
		self.set_status("C3 language server is not ready yet");
		self.toaster.show(
			cx,
			{ .title = "C3 language server is not ready yet", .kind = INFO, .duration = qbui::ms(2500) }
		);
		return;
	}

	kit::Editor* ed = tab.editor.get(cx)!!;
	sz caret = ed.caret();
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, caret);
	self.find_open = false;
	self.replace_open = false;
	self.goto_open = false;
	sync_find_state(self, cx);

	self.lsp.rename_open = true;
	self.lsp.rename_tab_id = tab.id;
	self.lsp.rename_pos = pos;
	@pool() {
		String word = identifier_under_caret(&ed.buffer.text, caret);
		replace_string(&self.lsp.rename_old_name, word);
		self.lsp.rename_input.@change(cx ; kit::TextField* tf) {
			tf.set_text(word);
			tf.act(cx, kit::TextAction.SELECT_ALL);
		};
	};
	cx.focus(self.lsp.rename_input);
}

<* Submit the inline Rename Symbol bar and send `textDocument/rename` to the C3 language server. *>
fn void Workspace.submit_rename_symbol(&self, Cx* cx) {
	if (!self.lsp.rename_open) return;
	@pool() {
		String new_name = self.lsp.rename_input.get(cx)!!.text().trim();
		if (!new_name.len) {
			self.set_status("Enter a new symbol name", is_error: true);
			return;
		}
		if (new_name == self.lsp.rename_old_name) {
			self.lsp.rename_open = false;
			restore_editor_focus(self, cx);
			return;
		}
		sz idx = find_tab_by_id(self, self.lsp.rename_tab_id);
		Tab* tab = idx >= 0 ? &self.tabs[idx] : self.active_tab();
		if (!tab || !is_lsp_tab(tab) || !self.lsp.client || !self.lsp.client.is_ready()) {
			self.lsp.rename_open = false;
			self.set_status("C3 language server is not running", is_error: true);
			restore_editor_focus(self, cx);
			return;
		}
		lsp_sync_tab_now(self, cx, tab);
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_rename(uri, self.lsp.rename_pos, new_name)) {
			self.lsp.rename_req_id = req_id;
			self.set_status(string::tformat("Renaming to %s…", new_name));
		} else {
			self.set_status("Rename request failed", is_error: true);
		}
	};
	self.lsp.rename_open = false;
	restore_editor_focus(self, cx);
}

<* Request `textDocument/codeAction` at the active C3 editor's selection and diagnostics. *>
fn void Workspace.request_code_actions(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) {
		self.set_status("Code Actions require a saved .c3 file");
		return;
	}
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) {
		self.set_status("C3 language server is not ready yet");
		self.toaster.show(
			cx,
			{ .title = "C3 language server is not ready yet", .kind = INFO, .duration = qbui::ms(2500) }
		);
		return;
	}
	lsp_sync_tab_now(self, cx, tab);
	kit::Editor* ed = tab.editor.get(cx)!!;
	kit::Selection sel = ed.selection();
	sz lo = math::min(sel.anchor, sel.caret);
	sz hi = math::max(sel.anchor, sel.caret);
	lsp::Range range = {
		.start = offset_to_lsp_position(&ed.buffer.text, lo),
		.end = offset_to_lsp_position(&ed.buffer.text, hi),
	};

	@pool() {
		List{lsp::Diagnostic} matching;
		matching.tinit();
		if (tab.syntax) {
			foreach (&d : tab.syntax.diagnostics) {
				if (d.range.end.line >= range.start.line && d.range.start.line <= range.end.line) {
					matching.push(*d);
				}
			}
		}
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_code_action(uri, range, matching.array_view())) {
			self.lsp.code_action_req_id = req_id;
		}
	};
}

<* Open the CommandPalette in CODE_ACTIONS mode with `actions`, or report when none are available. *>
fn void Workspace.open_code_actions_picker(&self, Cx* cx, lsp::CodeAction[] actions) {
	clear_code_actions(&self.palette_code_actions);
	if (!actions.len) {
		self.set_status("No code actions available");
		self.toaster.show(cx, { .title = "No code actions available", .kind = INFO, .duration = qbui::ms(2500) });
		return;
	}
	foreach (&a : actions) self.palette_code_actions.push(clone_code_action(mem, a));
	@pool() {
		kit::PaletteItem[] items = mem::temp_array(kit::PaletteItem, self.palette_code_actions.len());
		foreach (i, &a : self.palette_code_actions) {
			String detail = a.kind;
			if (a.preferred) {
				detail = detail.len ? string::tformat("%s · Preferred", detail) : "Preferred";
			}
			items[i] = {
				.label = a.title.len ? a.title : "Apply code action",
				.detail = detail,
				.icon = qbui::icon(Lucide.CIRCLE_CHECK),
			};
		}
		self.palette_mode = CODE_ACTIONS;
		self.palette.@change(cx ; kit::CommandPalette* pal) {
			pal.open_items(cx, items, placeholder: "Apply code action…", empty_message: "No code actions");
		};
	};
}

<* Apply the code action at `index` in `self.palette_code_actions` and restore editor focus. *>
fn void Workspace.apply_chosen_code_action(&self, Cx* cx, sz index) {
	if (index < 0 || index >= self.palette_code_actions.len()) return;
	lsp::CodeAction* action = &self.palette_code_actions[index];
	WorkspaceEditResult res = apply_lsp_text_edits(self, cx, action.edits.array_view());
	@pool() {
		if (res.edits > 0) {
			String msg = string::tformat(
				"Applied %s (%d %s in %d %s)",
				action.title.len ? action.title : "code action",
				res.edits,
				res.edits == 1 ? "edit" : "edits",
				res.files,
				res.files == 1 ? "file" : "files"
			);
			self.set_status(msg);
		} else if (res.failed_files > 0) {
			self.set_status("Failed to apply code action edits", is_error: true);
		} else {
			self.set_status("Code action made no edits");
		}
	};
	restore_editor_focus(self, cx);
}

<* Request `textDocument/signatureHelp` at the active C3 editor's caret. *>
fn void Workspace.show_signature_help(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) {
		self.set_status("Signature Help requires a saved .c3 file");
		return;
	}
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) {
		self.set_status("C3 language server is not ready yet");
		return;
	}
	lsp_sync_tab_now(self, cx, tab);
	kit::Editor* ed = tab.editor.get(cx)!!;
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, ed.caret());
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_signature_help(uri, pos)) {
			self.lsp.signature_req_id = req_id;
			self.lsp.signature_tab_id = tab.id;
			self.lsp.signature_line = pos.line;
		}
	};
}

<* Store `help` as the active signature help banner for `tab_id` on `line`, or dismiss when empty. *>
fn void Workspace.set_signature_help(&self, lsp::SignatureHelp* help, ulong tab_id, sz line) {
	self.lsp.signature_help.free(mem);
	if (!help || !help.signatures.len()) {
		self.lsp.signature_open = false;
		self.lsp.signature_tab_id = 0;
		return;
	}
	self.lsp.signature_help = clone_signature_help(mem, help);
	self.lsp.signature_open = true;
	self.lsp.signature_tab_id = tab_id;
	self.lsp.signature_line = line;
}

<* Dismiss the active Signature Help bar. *>
fn void Workspace.dismiss_signature_help(&self, Cx* cx) {
	if (!self.lsp.signature_open) return;
	self.lsp.signature_help.free(mem);
	self.lsp.signature_open = false;
	self.lsp.signature_tab_id = 0;
	restore_editor_focus(self, cx);
}

<*
 Format the active signature in `help` into a single-line display string allocated in `allocator`, populating `runs_out`
 with a monospace font run and bold primary highlight on the active parameter when found.
*>
fn String format_signature_help(
	Allocator allocator,
	lsp::SignatureHelp* help,
	Theme* t,
	FontId mono_font,
	List{TextRun}* runs_out
) {
	runs_out.clear();
	if (!help || !help.signatures.len()) return "";
	sz sig_idx = help.active_signature < help.signatures.len() ? help.active_signature : 0;
	lsp::Signature* sig = &help.signatures[sig_idx];
	String label = format_completion_detail(tmem, sig.label);
	if (!label.len) return "";

	DString out;
	out.init(allocator);
	sz label_start = 0;
	if (help.signatures.len() > 1) {
		out.appendf("(%d/%d) ", sig_idx + 1, help.signatures.len());
		label_start = out.len();
		runs_out.push({ .start = 0, .end = label_start, .color = t.muted });
	}
	out.append(label);
	sz label_end = out.len();
	runs_out.push({ .start = label_start, .end = label_end, .color = t.text, .font = mono_font });

	if (help.active_parameter >= 0 && help.active_parameter < sig.parameters.len()) {
		String param = format_completion_detail(tmem, sig.parameters[help.active_parameter]);
		if (param.len) {
			sz search_from = 0;
			if (try paren = label.index_of_char('(')) search_from = paren + 1;
			if (search_from < label.len) {
				if (try rel = label[search_from..].index_of(param)) {
					sz p_start = label_start + search_from + rel;
					sz p_end = p_start + param.len;
					qbui::overlay_run(
						runs_out,
						{
							.start = p_start,
							.end = p_end,
							.color = t.primary,
							.background = t.primary.alpha(28),
							.font = mono_font,
							.underline = true,
							.underline_color = t.primary,
						}
					);
				}
			}
		}
	}

	String text = out.copy_str(allocator);
	out.free();
	return text;
}

fn void apply_rename_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.rename_req_id) return;
	if (!ev.edits.len()) {
		self.set_status("Nothing to rename");
		self.toaster.show(cx, { .title = "Nothing to rename", .kind = INFO, .duration = qbui::ms(2500) });
		return;
	}
	WorkspaceEditResult res = apply_lsp_text_edits(self, cx, ev.edits.array_view());
	@pool() {
		if (res.edits > 0) {
			String msg = string::tformat(
				"Renamed in %d %s across %d %s",
				res.edits,
				res.edits == 1 ? "location" : "locations",
				res.files,
				res.files == 1 ? "file" : "files"
			);
			self.set_status(msg);
			self.toaster.show(cx, { .title = msg, .kind = SUCCESS, .duration = qbui::ms(2500) });
		} else {
			self.set_status("Rename failed to write edits", is_error: true);
		}
	};
}

fn void apply_code_action_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.code_action_req_id) return;
	self.open_code_actions_picker(cx, ev.actions.array_view());
}

fn void apply_signature_help_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.signature_req_id) return;
	if (!ev.signature_help.signatures.len()) {
		self.set_signature_help(null, 0, 0);
		self.set_status("No signature help available");
		return;
	}
	self.set_signature_help(&ev.signature_help, self.lsp.signature_tab_id, self.lsp.signature_line);
}

fn void render_rename_bar(Workspace* self, Cx* cx, Theme* t) @private {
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
		cx.on_key("enter", &Workspace.submit_rename_symbol)
	) {
		cx.icon(Lucide.PENCIL, { .w = 13, .color = t.primary });
		cx.text("Rename", { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
		cx.view(self.lsp.rename_input);
		kit::button(cx, "Rename", cx.on_click(&Workspace.submit_rename_symbol), PRIMARY);
		cx.box({ .grow = 1 });
		render_inline_icon_btn(cx, t, qbui::icon(Lucide.X), "Close", cx.on_click(&Workspace.close_inline_bar));
	};
}

fn void render_signature_help_bar(Workspace* self, Cx* cx, Theme* t, Tab* tab) @private {
	if (!self.lsp.signature_open || !tab || tab.id != self.lsp.signature_tab_id) return;
	kit::Editor* ed = tab.editor.get(cx)!!;
	sz cur_line = ed.buffer.text.line_of(ed.caret());
	if (cur_line != self.lsp.signature_line) {
		self.lsp.signature_open = false;
		return;
	}

	@pool() {
		List{TextRun} runs;
		runs.tinit();
		String text = format_signature_help(tmem, &self.lsp.signature_help, t, self.font, &runs);
		if (!text.len) return;

		Style bar = {
			.flex = ROW,
			.align = CENTER,
			.gap = t.space * 1.5f,
			.px = t.space * 2,
			.py = 3,
			.bg = t.surface,
			.clip = true,
		};
		cx.@div(bar) {
			cx.icon(Lucide.SQUARE_FUNCTION, { .w = 12, .color = t.primary });
			cx.styled_text(text, runs.array_view(), { .grow = 1, .font_size = t.font_size.sm, .ellipsis = true });
			render_inline_icon_btn(
				cx,
				t,
				qbui::icon(Lucide.X),
				"Dismiss signature help",
				cx.on_click(&Workspace.dismiss_signature_help)
			);
		};
		cx.box({ .h = 1, .bg = t.border });
	};
}

fn void resolve_and_sort_edits(rope::Rope* r, lsp::TextEdit[] edits, List{ResolvedTextEdit}* out) @private {
	foreach (i, &e : edits) {
		sz start = lsp_position_to_offset(r, e.range.start);
		sz end = lsp_position_to_offset(r, e.range.end);
		if (end < start) end = start;
		out.push({ .start = start, .end = end, .order = (sz)i, .new_text = e.new_text });
	}
	if (out.len() > 1) quicksort(out.array_view(), &compare_resolved_edits_desc);
}

fn int compare_resolved_edits_desc(ResolvedTextEdit a, ResolvedTextEdit b) @private {
	if (a.start != b.start) return a.start > b.start ? -1 : 1;
	if (a.end != b.end) return a.end > b.end ? -1 : 1;
	if (a.order != b.order) return a.order > b.order ? -1 : 1;
	return 0;
}

fn String identifier_under_caret(rope::Rope* r, sz caret) @private {
	sz len = r.len();
	sz pos = math::clamp(caret, (sz)0, len);
	sz a = pos;
	sz b = pos;
	while (a > 0 && is_word_char(r.byte_at(a - 1))) a--;
	while (b < len && is_word_char(r.byte_at(b))) b++;
	return b > a ? r.copy(tmem, a, b) : "";
}
