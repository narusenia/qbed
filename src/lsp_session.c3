// C3 language server (ccu-lsp) session for Workspace: lifecycle, document sync, diagnostics, completion,
// go to definition, and hover popups.
module qbed;
import kit_candidates::lsp, qbed::logging, qbed::syntax, qbui, qbui::entity, qbui::kit, rope, std::collections::list, std::collections::map, std::io::file, std::io::path, std::math, std::os::env, std::time;

<* Debounce delay before sending `textDocument/didChange` after typing. *>
const Duration LSP_SYNC_DEBOUNCE = qbui::ms(150);

<* Width of the diagnostic gutter strip rendered beside the code editor, in logical pixels. *>
const float DIAGNOSTIC_GUTTER_WIDTH = 18;

<* Maximum height of the LSP completion popup list, in logical pixels. *>
const float COMPLETION_MAX_HEIGHT = 240;

<* Row height of each item in the LSP completion popup, in logical pixels. *>
const float COMPLETION_ROW_HEIGHT = 24;

<* Kind of asynchronous message delivered to `Workspace.update`. *>
enum WorkspaceMsgKind {
	LSP_FRAME, // one Content-Length framed payload (or empty on EOF) read by Handle.spawn
	SYNC_LSP_DOCS, // debounced didChange flush for dirty C3 tabs
}

<* Message delivered to `Workspace.update` by LSP read tasks and debounce timers. *>
struct WorkspaceMsg {
	WorkspaceMsgKind kind;
	ulong session; // matches `LspState.session` for LSP_FRAME
	String raw_frame; // LibcAllocator-owned raw JSON payload (empty on EOF)
}

<* Input passed to the `Handle.spawn` worker that reads one framed LSP message from stdout. *>
struct LspReadJob {
	lsp::LspClient* client;
	ulong session;
}

<* Active LSP completion popup state owned by Workspace. *>
struct LspCompletion {
	bool open;
	ulong tab_id; // tab this popup belongs to
	sz anchor_offset; // byte offset in the rope where the completed prefix starts
	List{lsp::CompletionItem} items; // raw candidates returned by the server
	List{sz} filtered; // indices into `items` matching the current prefix
	sz selected; // index into `filtered`
	Scroll scroll;
	bool revealing;
}

<* Active LSP hover popup state owned by Workspace. *>
struct LspHover {
	bool open;
	ulong tab_id;
	sz caret_offset; // caret offset when hover was requested
	String contents; // heap-owned Markdown or plaintext returned by the server
	Scroll scroll;
}

<* Workspace-level C3 language server session and cached diagnostics. *>
struct LspState {
	bool enabled; // false when tests opt out of spawning ccu-lsp
	lsp::LspClient* client; // null until started or after stop
	ulong session; // incremented each start/stop to ignore stale task replies
	String root_dir; // heap path the running client was initialized with
	bool start_failed; // avoids repeated spawn attempts when ccu-lsp is absent
	TimerId sync_timer;
	HashMap{String, List{lsp::Diagnostic}} diagnostics; // keyed by exact LSP URI
	long completion_req_id;
	ulong completion_tab_id;
	long definition_req_id;
	ulong definition_tab_id;
	long hover_req_id;
	ulong hover_tab_id;
	LspCompletion completion;
	LspHover hover;
}

<* Error and warning counts for one file or the workspace. *>
struct DiagnosticCounts {
	sz errors;
	sz warnings;
}

<* Initialize empty LSP state in `self` with `enabled` controlling automatic server startup. *>
fn void LspState.init(&self, bool enabled) {
	self.enabled = enabled;
	self.diagnostics.init(mem);
	self.completion.items.init(mem);
	self.completion.filtered.init(mem);
}

<* Shut down any running language server and free all cached LSP state in `self`. *>
fn void LspState.free(&self) {
	if (self.client) {
		self.client.stop();
		self.client = null;
	}
	if (self.root_dir.ptr) self.root_dir.free(mem);
	clear_diagnostic_map(&self.diagnostics);
	self.diagnostics.free();
	clear_completion_items(&self.completion);
	self.completion.items.free();
	self.completion.filtered.free();
	if (self.hover.contents.ptr) self.hover.contents.free(mem);
	*self = { };
}

<* Canonical comparison key for a file path in `allocator` (normalizing slashes, macOS `/private`, and case). *>
fn String canonical_file_key(Allocator allocator, String raw_path) {
	if (!raw_path.len) return (String) { };
	DString out;
	out.init(allocator);
	foreach (char c : raw_path) out.append_char(c == '\\' ? '/' : c);
	String view = out.str_view();
	while (view.len > 1 && view[view.len - 1] == '/') view = view[:view.len - 1];
	$if env::DARWIN:
		if (view.starts_with(
			"/private/var/"
		) || view.starts_with("/private/tmp/") || view.starts_with("/private/etc/")) {
			view = view[8..];
		}
	$endif
	String result;
	$if env::DARWIN || env::WIN32:
		result = view.to_lower_copy(allocator);
	$else
		result = view.copy(allocator);
	$endif
	out.free();
	return result;
}

<* Find the nearest C3 project root containing `project.json` or `c3ro.json`, falling back to the file's directory. *>
fn String find_c3_project_root(Allocator allocator, String file_path, String workspace_root) {
	if (workspace_root.len) return workspace_root.copy(allocator);
	String dir = directory_of(file_path);
	if (!dir.len) return (String) { };
	@pool() {
		String cur = dir;
		for (int depth = 0; depth < 16 && cur.len; depth++) {
			if (file::exists(
				string::tformat("%s/project.json", cur)
			) || file::exists(string::tformat("%s/c3ro.json", cur))) {
				return cur.copy(allocator);
			}
			String parent = directory_of(cur);
			if (!parent.len || parent == cur) break;
			cur = parent;
		}
	};
	return dir.copy(allocator);
}

<* Convert a 0-based LSP Position `(line, utf16_col)` to a clamped byte offset in `r`. *>
fn sz lsp_position_to_offset(rope::Rope* r, lsp::Position pos) {
	sz lines = r.line_count();
	if (!lines) return 0;
	sz line = math::clamp(pos.line, (sz)0, lines - 1);
	sz start = r.line_start(line);
	sz end = line + 1 < lines ? r.line_start(line + 1) - 1 : r.len();
	@pool() {
		String text = r.copy(tmem, start, end);
		return start + lsp::utf16_col_to_byte(text, pos.character);
	};
}

<* Convert a byte offset in `r` to a 0-based LSP Position `(line, utf16_col)`. *>
fn lsp::Position offset_to_lsp_position(rope::Rope* r, sz offset) {
	sz clamped = math::clamp(offset, (sz)0, r.len());
	sz line = r.line_of(clamped);
	sz start = r.line_start(line);
	@pool() {
		String text = r.copy(tmem, start, clamped);
		return { .line = line, .character = lsp::byte_to_utf16_col(text, text.len) };
	};
}

<*
 Shut down the running C3 language server so any in-flight `Handle.spawn` stdout reader unblocks and finishes.
 Call before `App.free()` (which joins running tasks before freeing entities).
*>
fn void Workspace.stop_lsp(&self) {
	self.lsp.session++;
	if (self.lsp.client) {
		self.lsp.client.stop();
		self.lsp.client = null;
	}
}

<* Handle messages delivered by `Handle.spawn` LSP reader tasks and debounce timers. *>
fn void Workspace.update(&self, Cx* cx, WorkspaceMsg msg) {
	switch (msg.kind) {
		case LSP_FRAME:
			if (msg.session != self.lsp.session || !self.lsp.client) {
				lsp::free_raw_frame(msg.raw_frame);
				cx.skip_render();
				return;
			}
			bool eof = !msg.raw_frame.len;
			List{lsp::LspEvent} events;
			events.init(mem);
			defer events.free();

			bool produced = self.lsp.client.process_frame(msg.raw_frame, &events);
			foreach (&ev : events) {
				apply_lsp_event(self, cx, ev);
				ev.free(mem);
			}
			if (!eof && self.lsp.client) spawn_next_lsp_read(self, cx);
			if (!produced) cx.skip_render();
		case SYNC_LSP_DOCS:
			self.lsp.sync_timer = (TimerId)0;
			lsp_flush_dirty_tabs(self, cx);
			cx.skip_render();
	}
}

<* Request LSP completion at the active editor's caret, or fall back to built-in word completion when offline. *>
fn void Workspace.trigger_completion(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	if (!is_lsp_tab(tab) || !self.lsp.client || !self.lsp.client.is_ready()) {
		tab.editor.@change(cx ; kit::Editor* ed) {
			ed.act(cx, kit::EditorAction.COMPLETE);
		};
		return;
	}
	request_tab_completion(self, cx, tab, "");
}

<* Request `textDocument/definition` at the active C3 editor's caret and jump to the result across files. *>
fn void Workspace.go_to_definition(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) return;
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) {
		self.set_status("C3 language server is not ready yet");
		return;
	}
	lsp_sync_tab_now(self, cx, tab);
	kit::Editor* ed = tab.editor.get(cx)!!;
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, primary_caret(ed));
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_definition(uri, pos)) {
			self.lsp.definition_req_id = req_id;
			self.lsp.definition_tab_id = tab.id;
			close_lsp_hover(self);
			close_lsp_completion(self, cx);
		}
	};
}

<* Request `textDocument/hover` at the active C3 editor's caret and show its popup when the server replies. *>
fn void Workspace.show_hover(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) return;
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) {
		self.set_status("C3 language server is not ready yet");
		return;
	}
	lsp_sync_tab_now(self, cx, tab);
	kit::Editor* ed = tab.editor.get(cx)!!;
	sz caret = primary_caret(ed);
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, caret);
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_hover(uri, pos)) {
			self.lsp.hover_req_id = req_id;
			self.lsp.hover_tab_id = tab.id;
			self.lsp.hover.caret_offset = caret;
			close_lsp_completion(self, cx);
		}
	};
}

<* Jump the active editor's caret to the next diagnostic in the current tab (wrapping around). *>
fn void Workspace.next_diagnostic(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab || !tab.syntax || !tab.syntax.diagnostics.len()) {
		self.set_status("No diagnostics in this file");
		return;
	}
	kit::Editor* ed = tab.editor.get(cx)!!;
	lsp::Position cur = offset_to_lsp_position(&ed.buffer.text, primary_caret(ed));
	sz best = -1;
	foreach (i, &d : tab.syntax.diagnostics) {
		if (d.range.start.line > cur.line
			|| (d.range.start.line == cur.line && d.range.start.character > cur.character)) {
			best = i;
			break;
		}
	}
	if (best < 0) best = 0;
	lsp::Diagnostic* target = &tab.syntax.diagnostics[best];
	jump_tab_to_position(self, cx, tab, target.range.start);
	self.set_status(target.message, is_error: target.severity == ERROR);
}

<* Move the caret to the first diagnostic on `line` (0-based) and show its message. *>
fn void Workspace.focus_diagnostic_line(&self, Cx* cx, usz line) {
	Tab* tab = self.active_tab();
	if (!tab || !tab.syntax) return;
	foreach (&d : tab.syntax.diagnostics) {
		if (d.range.start.line == (sz)line) {
			jump_tab_to_position(self, cx, tab, d.range.start);
			self.set_status(d.message, is_error: d.severity == ERROR);
			cx.focus(tab.editor);
			return;
		}
	}
}

<* Move the highlight in the LSP completion popup by `delta` rows, wrapping around. *>
fn void Workspace.completion_step(&self, Cx* cx, int delta) {
	if (!self.lsp.completion.open || !self.lsp.completion.filtered.len()) {
		cx.propagate();
		cx.skip_render();
		return;
	}
	sz count = self.lsp.completion.filtered.len();
	self.lsp.completion.selected = (self.lsp.completion.selected + (sz)delta + count) % count;
	self.lsp.completion.revealing = true;
}

<* Accept the currently highlighted LSP completion item into the active editor. *>
fn void Workspace.completion_accept_selected(&self, Cx* cx) {
	if (!self.lsp.completion.open || !self.lsp.completion.filtered.len()) {
		cx.propagate();
		cx.skip_render();
		return;
	}
	self.completion_accept_row(cx, (usz)self.lsp.completion.selected);
}

<* Accept the filtered LSP completion item at `filtered_row` into the active editor. *>
fn void Workspace.completion_accept_row(&self, Cx* cx, usz filtered_row) {
	if (!self.lsp.completion.open || filtered_row >= (usz)self.lsp.completion.filtered.len()) return;
	sz idx = find_tab_by_id(self, self.lsp.completion.tab_id);
	if (idx < 0) {
		close_lsp_completion(self, cx);
		return;
	}
	Tab* tab = &self.tabs[idx];
	sz item_idx = self.lsp.completion.filtered[(sz)filtered_row];
	lsp::CompletionItem* item = &self.lsp.completion.items[item_idx];
	sz anchor = self.lsp.completion.anchor_offset;

	@pool() {
		String insertion = item.has_text_edit ? item.text_edit_new_text.tcopy()
			: (item.insert_text.len ? item.insert_text.tcopy() : item.label.tcopy());
		bool has_edit = item.has_text_edit;
		lsp::Range edit_range = item.text_edit_range;

		close_lsp_completion(self, cx);
		tab.editor.@change(cx ; kit::Editor* ed) {
			rope::Rope* r = &ed.buffer.text;
			sz caret = primary_caret(ed);
			sz from = has_edit ? lsp_position_to_offset(r, edit_range.start) : math::min(anchor, caret);
			sz to = has_edit ? lsp_position_to_offset(r, edit_range.end) : caret;
			if (from > to) from = to;
			ed.set_caret(to, from);
			ed.edit(insertion);
			ed.typing = false;
		};
		tab.syntax.lsp_dirty = true;
		lsp_schedule_sync(self, cx);
	};
	cx.focus(tab.editor);
}

<* Dismiss the LSP completion popup without modifying the buffer. *>
fn void Workspace.dismiss_completion(&self, Cx* cx) => close_lsp_completion(self, cx);

<* Dismiss the LSP hover popup. *>
fn void Workspace.dismiss_hover(&self, Cx* cx) => close_lsp_hover(self);

<* Count errors and warnings in `tab`'s current diagnostics. *>
fn DiagnosticCounts tab_diagnostic_counts(Tab* tab) {
	DiagnosticCounts counts;
	if (!tab || !tab.syntax) return counts;
	foreach (&d : tab.syntax.diagnostics) {
		if (d.severity == ERROR) counts.errors++;
		if (d.severity == WARNING) counts.warnings++;
	}
	return counts;
}

<* Return the first diagnostic on `line` (0-based) in `tab`, or null when none exists. *>
fn lsp::Diagnostic* first_diagnostic_on_line(Tab* tab, sz line) {
	if (!tab || !tab.syntax) return null;
	lsp::Diagnostic* best = null;
	foreach (&d : tab.syntax.diagnostics) {
		if (d.range.start.line <= line && line <= d.range.end.line) {
			if (!best || d.severity.ordinal < best.severity.ordinal) best = d;
		}
	}
	return best;
}

fn bool is_lsp_tab(Tab* tab) @private {
	return tab && tab.path.len > 0 && tab.syntax && tab.syntax.tree.language == syntax::Language.C3;
}

fn sz primary_caret(kit::Editor* ed) @private {
	if (!ed || !ed.selections.len()) return 0;
	return ed.selections[ed.primary].caret;
}

fn void lsp_ensure_started(Workspace* self, Cx* cx, String hint_path = "") @private {
	if (!self.lsp.enabled || self.lsp.client || self.lsp.start_failed) return;
	bool has_c3 = false;
	String target_path = hint_path;
	foreach (&tab : self.tabs) {
		if (is_lsp_tab(tab)) {
			has_c3 = true;
			if (!target_path.len) target_path = tab.path;
			break;
		}
	}
	if (!has_c3 && !hint_path.len) return;

	@pool() {
		String root = find_c3_project_root(tmem, target_path, self.root_dir);
		lsp::LspClient*? client = lsp::start({ "ccu-lsp" }, root, mem);
		if (catch err = client) {
			self.lsp.start_failed = true;
			logging::warn("cannot start ccu-lsp: %s", err);
			return;
		}
		self.lsp.client = client;
		self.lsp.session++;
		replace_string(&self.lsp.root_dir, root);
		logging::info("started ccu-lsp for %s", root.len ? root : "(no root)");
		spawn_next_lsp_read(self, cx);
	};
}

fn WorkspaceMsg read_lsp_frame_task(LspReadJob job) @private {
	return { .kind = LSP_FRAME, .session = job.session, .raw_frame = job.client.read_next_frame() };
}

fn void spawn_next_lsp_read(Workspace* self, Cx* cx) @private {
	if (!self.lsp.client) return;
	entity::Handle{Workspace} me = entity::current(cx);
	if (catch err = me.spawn(cx, &read_lsp_frame_task, (LspReadJob) { self.lsp.client, self.lsp.session })) {
		logging::error("cannot spawn LSP reader task: %s", err);
	}
}

fn void lsp_restart_for_root(Workspace* self, Cx* cx) @private {
	close_lsp_completion(self, cx);
	close_lsp_hover(self);
	self.stop_lsp();
	if ((ulong)self.lsp.sync_timer) {
		cx.cancel_timer(self.lsp.sync_timer);
		self.lsp.sync_timer = (TimerId)0;
	}
	self.lsp.start_failed = false;
	foreach (&tab : self.tabs) {
		if (tab.syntax) {
			tab.syntax.lsp_opened = false;
			tab.syntax.lsp_dirty = false;
		}
	}
	lsp_ensure_started(self, cx);
}

fn void lsp_configure_tab_editor(Tab* tab, kit::Editor* ed, bool lsp_enabled) @private {
	bool c3 = is_lsp_tab(tab);
	// shortcut: qbui gap kit::Editor completion has no external provider API, remove when qbui has it
	ed.complete_words = !(c3 && lsp_enabled);
	if (c3 && lsp_enabled) {
		remove_keymap_action(&ed.keymap, kit::EditorAction.COMPLETE);
	}
}

fn void lsp_tab_opened(Workspace* self, Cx* cx, Tab* tab) @private {
	if (!is_lsp_tab(tab)) return;
	if (try ed = tab.editor.get(cx)) lsp_configure_tab_editor(tab, ed, self.lsp.enabled);
	apply_cached_diagnostics_to_tab(self, cx, tab);
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) return;
	send_tab_did_open(self, cx, tab);
}

fn void lsp_tab_saved(Workspace* self, Cx* cx, Tab* tab) @private {
	if (!is_lsp_tab(tab)) return;
	if (try ed = tab.editor.get(cx)) lsp_configure_tab_editor(tab, ed, self.lsp.enabled);
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) return;
	lsp_sync_tab_now(self, cx, tab);
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		(void)self.lsp.client.did_save(uri);
	};
}

fn void lsp_tab_closed(Workspace* self, Cx* cx, Tab* tab) @private {
	if (self.lsp.completion.open && self.lsp.completion.tab_id == tab.id) close_lsp_completion(self, cx);
	if (self.lsp.hover.open && self.lsp.hover.tab_id == tab.id) close_lsp_hover(self);
	if (!self.lsp.client || !tab.syntax || !tab.syntax.lsp_opened || !tab.path.len) return;
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		(void)self.lsp.client.did_close(uri);
	};
	tab.syntax.lsp_opened = false;
}

fn void lsp_on_editor_changed(Workspace* self, Cx* cx, Tab* tab) @private {
	if (self.lsp.hover.open && self.lsp.hover.tab_id == tab.id) close_lsp_hover(self);
	if (!is_lsp_tab(tab)) return;
	tab.syntax.lsp_dirty = true;
	lsp_schedule_sync(self, cx);

	kit::Editor* ed = tab.editor.get(cx)!!;
	sz caret = primary_caret(ed);
	if (self.lsp.completion.open && self.lsp.completion.tab_id == tab.id) {
		if (caret < self.lsp.completion.anchor_offset) {
			close_lsp_completion(self, cx);
		} else {
			refilter_lsp_completion(self, ed);
		}
	}

	// Auto-trigger completion on LSP trigger characters (`.` or `:`).
	if (self.lsp.client && self.lsp.client.is_ready() && caret > 0) {
		char[1] ch = { ed.buffer.text.byte_at(caret - 1) };
		String s = (String)ch[..];
		if (self.lsp.client.is_trigger_char(s)) {
			request_tab_completion(self, cx, tab, s);
		}
	}
}

fn void lsp_schedule_sync(Workspace* self, Cx* cx) @private {
	if (!self.lsp.client || !self.lsp.client.is_ready()) return;
	if ((ulong)self.lsp.sync_timer) cx.cancel_timer(self.lsp.sync_timer);
	entity::Handle{Workspace} me = entity::current(cx);
	self.lsp.sync_timer = me.send_after(cx, LSP_SYNC_DEBOUNCE, (WorkspaceMsg) { .kind = SYNC_LSP_DOCS });
}

fn void lsp_flush_dirty_tabs(Workspace* self, Cx* cx) @private {
	if (!self.lsp.client || !self.lsp.client.is_ready()) return;
	foreach (&tab : self.tabs) {
		if (is_lsp_tab(tab) && tab.syntax.lsp_dirty) lsp_sync_tab_now(self, cx, tab);
	}
}

fn void lsp_sync_tab_now(Workspace* self, Cx* cx, Tab* tab) @private {
	if (!self.lsp.client || !self.lsp.client.is_ready() || !is_lsp_tab(tab)) return;
	if (!tab.syntax.lsp_opened) {
		send_tab_did_open(self, cx, tab);
		return;
	}
	if (!tab.syntax.lsp_dirty) return;
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		String text = tab.editor.get(cx)!!.text(tmem);
		tab.syntax.lsp_version++;
		if (@ok(self.lsp.client.did_change(uri, tab.syntax.lsp_version, text))) {
			tab.syntax.lsp_dirty = false;
		}
	};
}

fn void send_tab_did_open(Workspace* self, Cx* cx, Tab* tab) @private {
	if (!self.lsp.client || !self.lsp.client.is_ready() || !is_lsp_tab(tab) || tab.syntax.lsp_opened) return;
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		String text = tab.editor.get(cx)!!.text(tmem);
		tab.syntax.lsp_version = 1;
		if (@ok(self.lsp.client.did_open(uri, "c3", tab.syntax.lsp_version, text))) {
			tab.syntax.lsp_opened = true;
			tab.syntax.lsp_dirty = false;
		}
	};
}

fn void request_tab_completion(Workspace* self, Cx* cx, Tab* tab, String trigger_char) @private {
	lsp_sync_tab_now(self, cx, tab);
	kit::Editor* ed = tab.editor.get(cx)!!;
	sz caret = primary_caret(ed);
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, caret);
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_completion(uri, pos, trigger_char)) {
			self.lsp.completion_req_id = req_id;
			self.lsp.completion_tab_id = tab.id;
		}
	};
}

fn void apply_lsp_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	switch (ev.kind) {
		case INITIALIZED:
			logging::info("ccu-lsp initialized");
			foreach (&tab : self.tabs) {
				if (is_lsp_tab(tab)) send_tab_did_open(self, cx, tab);
			}
		case DIAGNOSTICS:
			apply_diagnostics_event(self, cx, ev);
		case COMPLETION:
			apply_completion_event(self, cx, ev);
		case DEFINITION:
			apply_definition_event(self, cx, ev);
		case HOVER:
			apply_hover_event(self, cx, ev);
		case SERVER_EXITED:
			logging::warn("ccu-lsp process exited");
			close_lsp_completion(self, cx);
			close_lsp_hover(self);
		case ERROR:
			logging::warn("ccu-lsp request %d error: %s", ev.request_id, ev.error_message);
	}
}

fn void apply_diagnostics_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (!ev.uri.len) return;
	@pool() {
		String fs_path = lsp::uri_to_path(tmem, ev.uri);
		String key = canonical_file_key(tmem, fs_path);
		logging::debug("diagnostics for %s: %d items", fs_path, ev.diagnostics.len());
		if (!key.len) return;

		// Store per exact URI so a server clearing an alias URI (e.g. /var vs /private/var)
		// does not wipe compiler diagnostics published under the canonical URI.
		if (try old = self.lsp.diagnostics.get(ev.uri)) {
			foreach (&d : old) d.free(mem);
			old.free();
			(void)self.lsp.diagnostics.remove(ev.uri);
		}
		if (ev.diagnostics.len() > 0) {
			List{lsp::Diagnostic} copy;
			copy.init(mem, ev.diagnostics.len());
			foreach (&d : ev.diagnostics) copy.push(d.clone(mem));
			self.lsp.diagnostics.set(ev.uri, copy);
		}

		foreach (&tab : self.tabs) {
			if (!tab.path.len) continue;
			if (canonical_file_key(tmem, tab.path) == key) {
				apply_cached_diagnostics_to_tab(self, cx, tab);
			}
		}
	};
}

fn void apply_cached_diagnostics_to_tab(Workspace* self, Cx* cx, Tab* tab) @private {
	if (!tab || !tab.path.len || !tab.syntax) return;
	@pool() {
		String tab_key = canonical_file_key(tmem, tab.path);
		foreach (&d : tab.syntax.diagnostics) d.free(mem);
		tab.syntax.diagnostics.clear();
		self.lsp.diagnostics.@each(; String uri, List{lsp::Diagnostic} list) {
			String uri_key = canonical_file_key(tmem, lsp::uri_to_path(tmem, uri));
			if (uri_key == tab_key) {
				foreach (&d : list) {
					if (!has_duplicate_diagnostic(&tab.syntax.diagnostics, d)) {
						tab.syntax.diagnostics.push(d.clone(mem));
					}
				}
			}
		};
		(void)tab.editor.notify(cx);
	};
}

fn bool has_duplicate_diagnostic(List{lsp::Diagnostic}* list, lsp::Diagnostic* cand) @private {
	foreach (&d : *list) {
		if (d.range.start.line == cand.range.start.line && d.range.start.character == cand.range.start.character
			&& d.severity == cand.severity
			&& d.message == cand.message) {
			return true;
		}
	}
	return false;
}

fn void apply_completion_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.completion_req_id) return;
	Tab* active = self.active_tab();
	if (!active || active.id != self.lsp.completion_tab_id) return;
	if (!ev.completions.len()) {
		close_lsp_completion(self, cx);
		return;
	}

	kit::Editor* ed = active.editor.get(cx)!!;
	sz caret = primary_caret(ed);
	sz start = word_prefix_start(&ed.buffer.text, caret);

	clear_completion_items(&self.lsp.completion);
	foreach (&ci : ev.completions) self.lsp.completion.items.push(ci.clone(mem));
	self.lsp.completion.tab_id = active.id;
	self.lsp.completion.anchor_offset = start;
	self.lsp.completion.scroll = { };
	self.lsp.completion.revealing = false;
	refilter_lsp_completion(self, ed);
	if (self.lsp.completion.filtered.len() > 0) {
		self.lsp.completion.open = true;
		suppress_completion_nav_keys(active, ed);
	} else {
		close_lsp_completion(self, cx);
	}
}

fn void apply_definition_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.definition_req_id) return;
	if (!ev.locations.len()) {
		self.set_status("No definition found");
		return;
	}
	lsp::Location* loc = &ev.locations[0];
	@pool() {
		String target_path = lsp::uri_to_path(tmem, loc.uri);
		if (!target_path.len) return;
		if (!self.open_file(cx, target_path)) return;
		Tab* active = self.active_tab();
		if (active) jump_tab_to_position(self, cx, active, loc.range.start);
	};
}

fn void apply_hover_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.hover_req_id) return;
	Tab* active = self.active_tab();
	if (!active || active.id != self.lsp.hover_tab_id) return;
	String text = ev.hover.contents.trim();
	if (!text.len) {
		close_lsp_hover(self);
		self.set_status("No hover information");
		return;
	}
	replace_string(&self.lsp.hover.contents, text);
	self.lsp.hover.tab_id = active.id;
	self.lsp.hover.open = true;
	self.lsp.hover.scroll = { };
}

fn void jump_tab_to_position(Workspace* self, Cx* cx, Tab* tab, lsp::Position pos) @private {
	tab.editor.@change(cx ; kit::Editor* ed) {
		sz offset = lsp_position_to_offset(&ed.buffer.text, pos);
		ed.set_caret(offset);
		reveal_editor_caret(ed, cx);
	};
	tab.syntax.pending_reveal = true;
	close_lsp_hover(self);
	close_lsp_completion(self, cx);
	cx.focus(tab.editor);
}

fn void reveal_editor_caret(kit::Editor* ed, Cx* cx) @private {
	if (!ed.row_height || ed.rows.len() != ed.buffer.text.line_count()) return;
	sz caret = primary_caret(ed);
	rope::Rope* r = &ed.buffer.text;
	sz line = r.line_of(caret);
	sz line_start = r.line_start(line);
	sz line_end = line + 1 < r.line_count() ? r.line_start(line + 1) - 1 : r.len();
	@pool() {
		String line_text = r.copy(tmem, line_start, line_end);
		Style st = {
			.font = ed.font,
			.font_size = ed.font_size ?: cx.theme().font_size.md,
			.line_height = ed.look.own_box ? ed.look.box.line_height : 0,
		};
		float wrap_w = ed.wrap_width > 0 ? ed.wrap_width : float::inf;
		TextLayout layout = cx.app.layout_text(line_text, wrap_w, st);
		float[<2>] p = layout.position_of(caret - line_start);
		ed.scroll.reveal(ed.text_left + p.x, ed.text_top + ed.rows.top(line) + p.y, 2, ed.row_height);
	};
}

fn void refilter_lsp_completion(Workspace* self, kit::Editor* ed) @private {
	self.lsp.completion.filtered.clear();
	sz caret = primary_caret(ed);
	sz anchor = math::min(self.lsp.completion.anchor_offset, caret);
	@pool() {
		String prefix = ed.buffer.text.copy(tmem, anchor, caret);
		String lower_prefix = prefix.to_lower_tcopy();
		// Exact/case-insensitive prefix matches first, then substring matches.
		foreach (i, &ci : self.lsp.completion.items) {
			if (!prefix.len || ci.label.starts_with(prefix)) {
				self.lsp.completion.filtered.push(i);
			}
		}
		if (prefix.len) {
			foreach (i, &ci : self.lsp.completion.items) {
				if (ci.label.starts_with(prefix)) continue;
				if (ci.label.to_lower_tcopy().starts_with(lower_prefix)) {
					self.lsp.completion.filtered.push(i);
				}
			}
			foreach (i, &ci : self.lsp.completion.items) {
				String low = ci.label.to_lower_tcopy();
				if (low.starts_with(lower_prefix)) continue;
				if (low.contains(lower_prefix)) self.lsp.completion.filtered.push(i);
			}
		}
	};
	self.lsp.completion.selected = 0;
	self.lsp.completion.scroll = { };
	self.lsp.completion.revealing = false;
	if (!self.lsp.completion.filtered.len()) self.lsp.completion.open = false;
}

fn void close_lsp_completion(Workspace* self, Cx* cx) @private {
	if (self.lsp.completion.tab_id) {
		sz idx = find_tab_by_id(self, self.lsp.completion.tab_id);
		if (idx >= 0) {
			Tab* tab = &self.tabs[idx];
			if (try ed = tab.editor.get(cx)) restore_completion_nav_keys(tab, ed);
		}
	}
	self.lsp.completion.open = false;
	self.lsp.completion.tab_id = 0;
	self.lsp.completion.selected = 0;
	clear_completion_items(&self.lsp.completion);
}

fn void close_lsp_hover(Workspace* self) @private {
	self.lsp.hover.open = false;
	self.lsp.hover.tab_id = 0;
	replace_string(&self.lsp.hover.contents, "");
}

fn void clear_completion_items(LspCompletion* comp) @private {
	foreach (&ci : comp.items) ci.free(mem);
	comp.items.clear();
	comp.filtered.clear();
}

fn void clear_diagnostic_map(HashMap{String, List{lsp::Diagnostic}}* map) @private {
	map.@each(; String k, List{lsp::Diagnostic} list) {
		foreach (&d : list) d.free(mem);
		list.free();
	};
	map.clear();
}

fn void suppress_completion_nav_keys(Tab* tab, kit::Editor* ed) @private {
	if (!tab || !tab.syntax || tab.syntax.keymap_suppressed) return;
	// shortcut: qbui gap kit::Editor completion has no external provider API, remove when qbui has it
	remove_keymap_action(&ed.keymap, kit::EditorAction.UP);
	remove_keymap_action(&ed.keymap, kit::EditorAction.DOWN);
	remove_keymap_action(&ed.keymap, kit::EditorAction.NEWLINE);
	remove_keymap_action(&ed.keymap, kit::EditorAction.TAB);
	tab.syntax.keymap_suppressed = true;
}

fn void restore_completion_nav_keys(Tab* tab, kit::Editor* ed) @private {
	if (!tab || !tab.syntax || !tab.syntax.keymap_suppressed) return;
	(void)ed.keymap.bind("up", kit::EditorAction.UP);
	(void)ed.keymap.bind("down", kit::EditorAction.DOWN);
	(void)ed.keymap.bind("enter", kit::EditorAction.NEWLINE);
	(void)ed.keymap.bind("tab", kit::EditorAction.TAB);
	tab.syntax.keymap_suppressed = false;
}

fn void remove_keymap_action(qbui::keymap::Keymap{kit::EditorAction}* km, kit::EditorAction action) @private {
	for (sz i = 0; i < km.bindings.len();) {
		if (km.bindings[i].action == action) {
			km.bindings.remove_at(i);
		} else {
			i++;
		}
	}
}

fn sz word_prefix_start(rope::Rope* r, sz caret) @private {
	sz start = math::clamp(caret, (sz)0, r.len());
	while (start > 0 && is_ident_byte(r.byte_at(start - 1))) start--;
	return start;
}

fn bool is_ident_byte(char c) @private {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
}

fn float[3] caret_anchor_in_editor(kit::Editor* ed, Cx* cx) @private {
	if (!ed || !cx.app.fonts.loaded) return { 0, 0, 20 };
	sz caret = primary_caret(ed);
	rope::Rope* r = &ed.buffer.text;
	sz line = r.line_of(caret);
	sz line_start = r.line_start(line);
	sz line_end = line + 1 < r.line_count() ? r.line_start(line + 1) - 1 : r.len();
	float row_h = ed.row_height > 0 ? ed.row_height : 20;
	float top = ed.rows.len() == r.line_count() ? ed.rows.top(line) : (float)line * row_h;
	@pool() {
		String line_text = r.copy(tmem, line_start, line_end);
		Style st = {
			.font = ed.font,
			.font_size = ed.font_size ?: cx.theme().font_size.md,
			.line_height = ed.look.own_box ? ed.look.box.line_height : 0,
		};
		float wrap_w = ed.wrap_width > 0 ? ed.wrap_width : float::inf;
		TextLayout layout = cx.app.layout_text(line_text, wrap_w, st);
		float[<2>] p = layout.position_of(caret - line_start);
		return {
			math::max(0f, ed.text_left + p.x - ed.scroll.x),
			math::max(0f, ed.text_top + top + p.y - ed.scroll.y),
			row_h,
		};
	};
}

fn void render_diagnostic_gutter(Workspace* self, Cx* cx, Theme* t, Tab* tab, kit::Editor* ed) @private {
	// shortcut: qbui gap kit::Editor has no gutter markers, remove when qbui has it
	if (!tab || !tab.syntax || !tab.syntax.diagnostics.len() || !ed) {
		cx.box({ .w = DIAGNOSTIC_GUTTER_WIDTH, .bg = t.background });
		return;
	}
	cx.@div({ .flex = COLUMN, .w = DIAGNOSTIC_GUTTER_WIDTH, .bg = t.background, .clip = true }) {
		rope::Rope* r = &ed.buffer.text;
		sz line_count = r.line_count();
		float row_h = ed.row_height > 0 ? ed.row_height : 20;
		float view_h = ed.scroll.view_h > 0 ? ed.scroll.view_h : qbui::LIST_FIRST_VIEW;
		bool has_rows = ed.rows.len() == line_count;
		sz first_line = has_rows ? ed.rows.row_at(ed.scroll.y) : (sz)math::max(0f, ed.scroll.y / row_h);

		for (sz row = first_line; row < line_count; row++) {
			float top = has_rows ? ed.rows.top(row) : (float)row * row_h;
			float y = ed.text_top + top - ed.scroll.y;
			if (y > view_h + row_h) break;
			if (y + row_h < 0) continue;

			lsp::Diagnostic* diag = first_diagnostic_on_line(tab, row);
			if (!diag) continue;
			Color color = diagnostic_color(t, diag.severity);
			Lucide icon = diagnostic_icon(diag.severity);
			Style mark_style = {
				.overlay = true,
				.x = 0,
				.y = y,
				.w = DIAGNOSTIC_GUTTER_WIDTH,
				.h = row_h,
				.align = CENTER,
				.justify = CENTER,
				.cursor = POINTER,
			};
			String tip = diag.message.len ? diag.message : "Diagnostic";
			kit::@tooltip(cx, tip, mark_style, side: RIGHT) {
				cx.@div(
					{ .w = DIAGNOSTIC_GUTTER_WIDTH, .h = row_h, .align = CENTER, .justify = CENTER },
					cx.on_click(&Workspace.focus_diagnostic_line, (usz)row)
				) {
					cx.icon(icon, { .w = 11, .color = color });
				};
			};
		}
	};
}

fn void render_lsp_completion_popup(Workspace* self, Cx* cx, Theme* t, Tab* tab, kit::Editor* ed) @private {
	LspCompletion* comp = &self.lsp.completion;
	if (!comp.open || !tab || comp.tab_id != tab.id || !comp.filtered.len()) return;
	float[3] anchor = caret_anchor_in_editor(ed, cx);
	sz count = comp.filtered.len();
	float pad = t.space / 2;
	float content_h = (float)count * COMPLETION_ROW_HEIGHT + pad * 2;
	float list_h = math::min(content_h, COMPLETION_MAX_HEIGHT);
	if (comp.revealing) {
		if (!comp.scroll.view_h) comp.scroll.view_h = list_h;
		comp.scroll.reveal(0, pad + (float)comp.selected * COMPLETION_ROW_HEIGHT, 1, COMPLETION_ROW_HEIGHT);
		comp.revealing = false;
	}

	Style popup_style = {
		.flex = COLUMN,
		.w = 340,
		.bg = t.popover,
		.border = 1,
		.border_color = t.border,
		.rounded = t.radius.md,
		.shadow = t.shadow,
		.clip = true,
	};
	// shortcut: qbui gap kit::Editor completion has no external provider API, remove when qbui has it
	cx.@popup(
		{ .x = anchor[0], .y = anchor[1], .w = 2, .h = anchor[2], .side = BELOW, .gap = 2 },
		popup_style,
		cx.on_dismiss(&Workspace.dismiss_completion)
	) {
		Style list_style = {
			.h = list_h,
			.py = pad,
			.scroll_bar = { .width = 6, .color = t.muted.alpha(72) },
		};
		cx.@uniform_list(&comp.scroll, count, COMPLETION_ROW_HEIGHT, list_style ; sz row) {
			sz item_idx = comp.filtered[row];
			lsp::CompletionItem* ci = &comp.items[item_idx];
			bool active = row == comp.selected;
			Style row_style = {
				.flex = ROW,
				.align = CENTER,
				.h = COMPLETION_ROW_HEIGHT,
				.px = t.space * 2,
				.gap = t.space * 2,
				.bg = active ? t.selection : { },
				.hover = { .bg = active ? t.selection : t.hover },
				.cursor = POINTER,
			};
			cx.@div(row_style, cx.on_click(&Workspace.completion_accept_row, (usz)row)) {
				String badge = completion_kind_tag(ci.kind);
				cx.text(
					badge,
					{ .w = 22, .color = completion_kind_color(t, ci.kind), .font_size = t.font_size.sm, .nowrap = true }
				);
				cx.text(ci.label, { .font = self.font, .font_size = t.font_size.sm, .color = t.text, .nowrap = true });
				if (ci.detail.len) {
					cx.text(
						first_line_view(ci.detail),
						{ .color = t.muted, .font_size = t.font_size.sm, .ellipsis = true, .grow = 1 }
					);
				}
			};
		};
	};
}

fn void render_lsp_hover_popup(Workspace* self, Cx* cx, Theme* t, Tab* tab, kit::Editor* ed) @private {
	LspHover* hover = &self.lsp.hover;
	if (!hover.open || !tab || hover.tab_id != tab.id || !hover.contents.len) return;
	if (primary_caret(ed) != hover.caret_offset) {
		close_lsp_hover(self);
		return;
	}
	float[3] anchor = caret_anchor_in_editor(ed, cx);
	Style popup_style = {
		.flex = COLUMN,
		.max_w = 540,
		.max_h = 280,
		.p = t.space * 2.5f,
		.gap = t.space * 1.5f,
		.bg = t.popover,
		.border = 1,
		.border_color = t.border,
		.rounded = t.radius.md,
		.shadow = t.shadow,
		.scroll = &hover.scroll,
		.scroll_bar = { .width = 6, .color = t.muted.alpha(72) },
	};
	// shortcut: qbui gap kit::Editor has no pointer-hover or hover popup API, remove when qbui has it
	cx.@popup(
		{ .x = anchor[0], .y = anchor[1], .w = 2, .h = anchor[2], .side = BELOW, .gap = 4 },
		popup_style,
		cx.on_dismiss(&Workspace.dismiss_hover)
	) {
		render_hover_markdown(self, cx, t, hover.contents);
	};
}

fn void render_hover_markdown(Workspace* self, Cx* cx, Theme* t, String text) @private {
	sz pos = 0;
	while (pos < text.len) {
		if (try fence = text[pos..].index_of("```")) {
			String prose = text[pos:fence].trim();
			if (prose.len) {
				cx.text(prose, { .color = t.text, .font_size = t.font_size.sm, .max_w = 500 });
			}
			sz after_open = pos + fence + 3;
			while (after_open < text.len && text[after_open] != '\n') after_open++;
			if (after_open < text.len && text[after_open] == '\n') after_open++;
			sz close_pos = text.len;
			if (try end_fence = text[after_open..].index_of("```")) {
				close_pos = after_open + end_fence;
				pos = close_pos + 3;
				while (pos < text.len && (text[pos] == '\r' || text[pos] == '\n')) pos++;
			} else {
				pos = text.len;
			}
			String code = text[after_open:close_pos - after_open].trim_right("\r\n");
			if (code.len) {
				cx.@div(
					{
						.px = t.space * 2,
						.py = t.space * 1.5f,
						.bg = t.surface,
						.border = 1,
						.border_color = t.border,
						.rounded = t.radius.sm,
					}
				) {
					cx.text(code, { .font = self.font, .font_size = t.font_size.sm, .color = t.text, .max_w = 490 });
				};
			}
		} else {
			String rest = text[pos..].trim();
			if (rest.len) {
				cx.text(rest, { .color = t.text, .font_size = t.font_size.sm, .max_w = 500 });
			}
			break;
		}
	}
}

fn void overlay_diagnostic_runs(
	List{lsp::Diagnostic}* diags,
	Theme* theme,
	sz row,
	String line,
	List{TextRun}* runs
) @private {
	if (!diags || !diags.len() || !line.len) return;
	// shortcut: qbui gap TextRun lacks underline_color and wavy underline style, remove when qbui has it
	foreach (&d : *diags) {
		if (row < d.range.start.line || row > d.range.end.line) continue;
		sz a = d.range.start.line == row ? lsp::utf16_col_to_byte(line, d.range.start.character) : 0;
		sz b = d.range.end.line == row ? lsp::utf16_col_to_byte(line, d.range.end.character) : line.len;
		if (a >= line.len) a = prev_utf8_char_start(line, line.len);
		if (b <= a) b = next_utf8_char_end(line, a);
		if (b <= a) continue;
		Color tint = diagnostic_tint(theme, d.severity);
		apply_span_to_runs(runs, a, b, tint);
	}
}

fn void apply_span_to_runs(List{TextRun}* runs, sz start, sz end, Color tint) @private {
	List{TextRun} merged;
	merged.tinit(runs.len() + 4);
	sz cursor = start;
	foreach (run : *runs) {
		if (run.end <= start || run.start >= end) {
			if (cursor < end && run.start >= end) {
				merged.push({ .start = cursor, .end = end, .background = tint, .underline = true });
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
			merged.push({ .start = cursor, .end = ov_start, .background = tint, .underline = true });
		}
		TextRun mid = run;
		mid.start = ov_start;
		mid.end = ov_end;
		mid.underline = true;
		if (!mid.background.a) mid.background = tint;
		merged.push(mid);
		cursor = ov_end;
		if (run.end > end) {
			TextRun after = run;
			after.start = end;
			merged.push(after);
		}
	}
	if (cursor < end) {
		merged.push({ .start = cursor, .end = end, .background = tint, .underline = true });
	}
	runs.clear();
	foreach (r : merged) runs.push(r);
}

fn sz prev_utf8_char_start(String s, sz at) @private {
	if (at <= 0) return 0;
	at--;
	while (at > 0 && (s[at] & 0xC0) == 0x80) at--;
	return at;
}

fn sz next_utf8_char_end(String s, sz at) @private {
	if (at >= s.len) return s.len;
	at++;
	while (at < s.len && (s[at] & 0xC0) == 0x80) at++;
	return at;
}

fn Color diagnostic_color(Theme* t, lsp::DiagnosticSeverity sev) @private {
	switch (sev) {
		case ERROR: return t.danger;
		case WARNING: return t.warning;
		case INFORMATION: return t.primary;
		case HINT: return t.muted;
	}
}

fn Color diagnostic_tint(Theme* t, lsp::DiagnosticSeverity sev) @private {
	char alpha = t.dark ? 44 : 30;
	return diagnostic_color(t, sev).alpha(alpha);
}

fn Lucide diagnostic_icon(lsp::DiagnosticSeverity sev) @private {
	switch (sev) {
		case ERROR: return Lucide.CIRCLE_X;
		case WARNING: return Lucide.TRIANGLE_ALERT;
		case INFORMATION: return Lucide.INFO;
		case HINT: return Lucide.INFO;
	}
}

fn String completion_kind_tag(int kind) @private {
	switch (kind) {
		case 2:
		case 3:
		case 4: return "fn";
		case 5:
		case 10: return "fld";
		case 6: return "var";
		case 7:
		case 8:
		case 22:
		case 23: return "ty";
		case 9: return "mod";
		case 13:
		case 20: return "en";
		case 14: return "kw";
		case 15: return "sn";
		case 21: return "con";
		default: return "sym";
	}
}

fn Color completion_kind_color(Theme* t, int kind) @private {
	syntax::SyntaxPalette p = syntax_palette(t);
	switch (kind) {
		case 2:
		case 3:
		case 4: return p.function;
		case 5:
		case 10: return p.property;
		case 7:
		case 8:
		case 13:
		case 22:
		case 23: return p.type;
		case 9: return p.module_name;
		case 14: return p.keyword;
		case 20:
		case 21: return p.constant;
		default: return t.muted;
	}
}

fn String first_line_view(String s) @private {
	if (try nl = s.index_of_char('\n')) return s[:nl].trim();
	return s.trim();
}
