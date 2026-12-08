// C3 language server (ccu-lsp) session for Workspace: lifecycle, document sync, diagnostics,
// app-supplied editor completion, go to definition, and editor hover.
module qbed;
import qbui::kit::lsp, qbed::logging, qbed::syntax, qbui, qbui::entity, qbui::kit, rope, std::collections::list, std::collections::map, std::io::file, std::io::path, std::math, std::os::env, std::sort, std::time;

<* Debounce delay before sending `textDocument/didChange` after typing. *>
const Duration LSP_SYNC_DEBOUNCE = qbui::ms(150);

<* Width of the editor's diagnostic marker column, in logical pixels. *>
const float DIAGNOSTIC_GUTTER_WIDTH = 18;

<* Maximum lines kept in a hover popup before truncating with an ellipsis. *>
const sz MAX_HOVER_LINES = 14;

<* Maximum UTF-8 characters per line in a hover popup. *>
const sz MAX_HOVER_LINE_CHARS = 84;

<* Kind of asynchronous message delivered to `Workspace.update`. *>
enum WorkspaceMsgKind {
	SYNC_LSP_DOCS, // debounced didChange flush for dirty C3 tabs
	PROJECT_SEARCH_DONE, // completed workspace-wide text search result
}

<* Message delivered to `Workspace.update` by background tasks and debounce timers. *>
struct WorkspaceMsg {
	WorkspaceMsgKind kind;
	ProjectSearchResult* search_result; // LibcAllocator-owned payload for PROJECT_SEARCH_DONE
}

<* Workspace-level C3 language server session and cached diagnostics. *>
struct LspState {
	bool enabled; // false when tests opt out of spawning ccu-lsp
	lsp::LspClient* client; // null until started or after stop
	String root_dir; // heap path the running client was initialized with
	bool start_failed; // avoids repeated spawn attempts when ccu-lsp is absent
	ulong status_toast; // active LOADING toast id while ccu-lsp initializes; 0 = none
	TimerId sync_timer;
	HashMap{String, List{lsp::Diagnostic}} diagnostics; // keyed by exact LSP URI
	List{String} diagnostic_uris; // sorted owned URIs matching `diagnostics` keys for the Problems panel
	long completion_req_id;
	ulong completion_tab_id;
	long definition_req_id;
	ulong definition_tab_id;
	long references_req_id;
	long rename_req_id;
	long code_action_req_id;
	long signature_req_id;
	long hover_req_id;
	ulong hover_tab_id;
	bool rename_open;
	entity::Handle{kit::TextField} rename_input;
	ulong rename_tab_id;
	lsp::Position rename_pos;
	String rename_old_name; // heap copy of the original identifier shown in the Rename bar
	bool signature_open;
	ulong signature_tab_id;
	sz signature_line;
	lsp::SignatureHelp signature_help;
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
	self.diagnostic_uris.init(mem);
}

<* Shut down any running language server and free all cached LSP state in `self`. *>
fn void LspState.free(&self) {
	if (self.client) {
		self.client.stop();
		self.client = null;
	}
	if (self.root_dir.ptr) self.root_dir.free(mem);
	if (self.rename_old_name.ptr) self.rename_old_name.free(mem);
	self.signature_help.free(mem);
	clear_diagnostic_map(&self.diagnostics);
	self.diagnostics.free();
	clear_diagnostic_uris(&self.diagnostic_uris);
	self.diagnostic_uris.free();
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

<* Stop the C3 language server before `App.free` joins background tasks. *>
fn void Workspace.stop(&self) => self.stop_lsp();

<* Shut down the running C3 language server cleanly. *>
fn void Workspace.stop_lsp(&self) {
	if (self.lsp.client) {
		self.lsp.client.stop();
		self.lsp.client = null;
	}
}

<* Receive stdout/stderr/exit events from the `lsp::run` child process and apply decoded LSP events. *>
fn void Workspace.lsp_output(&self, Cx* cx, ProcessOutput output) {
	if (!self.lsp.client) return cx.skip_render();
	List{lsp::LspEvent} events;
	events.init(mem);
	defer events.free();

	bool produced = self.lsp.client.receive(output, &events);
	foreach (&ev : events) {
		apply_lsp_event(self, cx, ev);
		ev.free(mem);
	}
	if (output.kind == EXITED) self.stop_lsp();
	if (!produced && output.kind != EXITED) cx.skip_render();
}

<* Handle messages delivered by background tasks and debounce timers. *>
fn void Workspace.update(&self, Cx* cx, WorkspaceMsg msg) {
	switch (msg.kind) {
		case SYNC_LSP_DOCS:
			self.lsp.sync_timer = (TimerId)0;
			lsp_flush_dirty_tabs(self, cx);
			cx.skip_render();
		case PROJECT_SEARCH_DONE:
			apply_project_search_result(self, msg.search_result);
	}
}

<* Trigger completion in the active editor (delegating to `editor.on_completion_asked` for C3 files). *>
fn void Workspace.trigger_completion(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	tab.editor.@change(cx ; kit::Editor* ed) {
		ed.act(cx, kit::TextAction.COMPLETE);
	};
}

<*
 Answer `editor.on_completion_asked` from a tab's editor by querying `ccu-lsp` (or falling back to word completion).
*>
fn void Workspace.completion_asked(&self, Cx* cx, ulong tab_id) {
	if (self.pending != NONE || self.palette_open(cx)) return cx.skip_render();
	sz idx = find_tab_by_id(self, tab_id);
	Tab* tab = idx >= 0 ? &self.tabs[idx] : self.active_tab();
	if (!tab) return cx.skip_render();
	if (!is_lsp_tab(tab) || !self.lsp.client || !self.lsp.client.is_ready()) {
		tab.editor.@change(cx ; kit::Editor* ed) {
			ed.complete();
		};
		return cx.skip_render();
	}
	kit::Editor* ed = tab.editor.get(cx)!!;
	sz caret = ed.caret();
	String trigger = "";
	char[1] ch;
	if (caret > 0) {
		ch[0] = ed.buffer.text.byte_at(caret - 1);
		String s = (String)ch[..];
		if (self.lsp.client.is_trigger_char(s)) trigger = s;
	}
	request_tab_completion(self, cx, tab, trigger);
	cx.skip_render();
}

<* Answer `editor.on_hover_asked` from a tab's editor by querying `ccu-lsp` at `editor.hover_at`. *>
fn void Workspace.hover_asked(&self, Cx* cx, ulong tab_id) {
	if (self.pending != NONE || self.palette_open(cx)) return cx.skip_render();
	sz idx = find_tab_by_id(self, tab_id);
	Tab* tab = idx >= 0 ? &self.tabs[idx] : self.active_tab();
	if (!tab || !is_lsp_tab(tab) || !self.lsp.client || !self.lsp.client.is_ready()) return cx.skip_render();
	kit::Editor* ed = tab.editor.get(cx)!!;
	if (ed.hover_at < 0) return cx.skip_render();
	request_tab_hover(self, cx, tab, ed.hover_at);
	cx.skip_render();
}

<* Request `textDocument/references` at the active C3 editor's caret and open the location picker. *>
fn void Workspace.find_references(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) {
		self.set_status("Find References requires a saved .c3 file");
		return;
	}
	lsp_ensure_started(self, cx, tab.path);
	if (!self.lsp.client || !self.lsp.client.is_ready()) {
		self.set_status("C3 language server is not running", is_error: true);
		return;
	}
	lsp_sync_tab_now(self, cx, tab);
	kit::Editor* ed = tab.editor.get(cx)!!;
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, ed.caret());
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_references(uri, pos)) {
			self.lsp.references_req_id = req_id;
		}
	};
}

<* Request `textDocument/definition` at the active C3 editor's caret and jump to the result across files. *>
fn void Workspace.go_to_definition(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) return;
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
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, ed.caret());
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_definition(uri, pos)) {
			self.lsp.definition_req_id = req_id;
			self.lsp.definition_tab_id = tab.id;
		}
	};
}

<* Request `textDocument/hover` at the active C3 editor's caret and display it in the editor's hover popup. *>
fn void Workspace.show_hover(&self, Cx* cx) {
	if (self.pending != NONE || self.palette_open(cx)) return;
	Tab* tab = self.active_tab();
	if (!tab || !is_lsp_tab(tab)) return;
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
	ed.hover_at = caret;
	request_tab_hover(self, cx, tab, caret);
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
	lsp::Position cur = offset_to_lsp_position(&ed.buffer.text, ed.caret());
	sz best = -1;
	foreach (i, &d : tab.syntax.diagnostics) {
		if (d.range.start.line > cur.line
			|| (d.range.start.line == cur.line && d.range.start.character > cur.character)) {
			best = i;
			break;
		}
	}
	if (best < 0) best = 0;
	record_nav_point(self, cx);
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

<* Return the highest-severity diagnostic covering `line` (0-based) in `tab`, or null when none exists. *>
fn lsp::Diagnostic* first_diagnostic_on_line(Tab* tab, sz line) {
	if (!tab || !tab.syntax) return null;
	return first_diagnostic_in_list(&tab.syntax.diagnostics, line);
}

fn lsp::Diagnostic* first_diagnostic_in_list(List{lsp::Diagnostic}* diags, sz line) @private {
	if (!diags) return null;
	lsp::Diagnostic* best = null;
	foreach (&d : *diags) {
		if (d.range.start.line <= line && line <= d.range.end.line) {
			if (!best || d.severity.ordinal < best.severity.ordinal) best = d;
		}
	}
	return best;
}

fn bool is_lsp_tab(Tab* tab) @private {
	return tab && tab.path.len > 0 && tab.syntax && tab.syntax.tree.language == syntax::Language.C3;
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
		lsp::LspClient*? client = lsp::run(cx, { "ccu-lsp" }, root, &Workspace.lsp_output, allocator: mem);
		if (catch err = client) {
			self.lsp.start_failed = true;
			logging::warn("cannot start ccu-lsp: %s", err);
			self.append_output(string::tformat("cannot start ccu-lsp: %s", err));
			self.toaster.show(
				cx,
				{
					.title = "C3 language server failed to start",
					.description = string::tformat("ccu-lsp: %s", err),
					.kind = ERROR,
					.duration = kit::TOAST_FOREVER,
					.action = "Restart",
					.on_action = cx.handler(&Workspace.restart_lsp),
				}
			);
			return;
		}
		self.lsp.client = client;
		replace_string(&self.lsp.root_dir, root);
		String label = root.len ? file_name(root) : "workspace";
		self.lsp.status_toast = self.toaster.show(
			cx,
			{ .title = "Starting ccu-lsp…", .description = label, .kind = LOADING }
		);
		logging::info("started ccu-lsp for %s", root.len ? root : "(no root)");
		self.append_output(string::tformat("started ccu-lsp for %s", root.len ? root : "(no root)"));
	};
}

fn void lsp_restart_for_root(Workspace* self, Cx* cx) @private {
	self.stop_lsp();
	if (self.lsp.status_toast) {
		self.toaster.dismiss(cx, self.lsp.status_toast);
		self.lsp.status_toast = 0;
	}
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
	ed.app_completes = c3 && lsp_enabled;
	ed.complete_after = ".:";
	ed.complete_words = true;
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
	if (!self.lsp.client || !tab.syntax || !tab.syntax.lsp_opened || !tab.path.len) return;
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		(void)self.lsp.client.did_close(uri);
	};
	tab.syntax.lsp_opened = false;
}

fn void lsp_on_editor_changed(Workspace* self, Cx* cx, Tab* tab) @private {
	if (!is_lsp_tab(tab)) return;
	tab.syntax.lsp_dirty = true;
	lsp_schedule_sync(self, cx);
}

fn void lsp_schedule_sync(Workspace* self, Cx* cx) @private {
	if (!self.lsp.client || !self.lsp.client.is_ready()) return;
	if ((ulong)self.lsp.sync_timer) cx.cancel_timer(self.lsp.sync_timer);
	self.lsp.sync_timer = cx.send_after(LSP_SYNC_DEBOUNCE, (WorkspaceMsg) { .kind = SYNC_LSP_DOCS });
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
	sz caret = ed.caret();
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, caret);
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_completion(uri, pos, trigger_char)) {
			self.lsp.completion_req_id = req_id;
			self.lsp.completion_tab_id = tab.id;
		}
	};
}

fn void request_tab_hover(Workspace* self, Cx* cx, Tab* tab, sz byte_offset) @private {
	lsp_sync_tab_now(self, cx, tab);
	kit::Editor* ed = tab.editor.get(cx)!!;
	lsp::Position pos = offset_to_lsp_position(&ed.buffer.text, byte_offset);
	@pool() {
		String uri = lsp::path_to_uri(tmem, tab.path);
		if (try req_id = self.lsp.client.request_hover(uri, pos)) {
			self.lsp.hover_req_id = req_id;
			self.lsp.hover_tab_id = tab.id;
		}
	};
}

fn void apply_lsp_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	switch (ev.kind) {
		case INITIALIZED:
			logging::info("ccu-lsp initialized");
			self.append_output("ccu-lsp initialized");
			if (self.lsp.status_toast) {
				@pool() {
					String label = self.lsp.root_dir.len ? file_name(self.lsp.root_dir) : "workspace";
					self.toaster.update(
						cx,
						self.lsp.status_toast,
						{
							.title = "ccu-lsp ready",
							.description = label,
							.kind = SUCCESS,
							.duration = qbui::ms(2500),
						}
					);
				};
				self.lsp.status_toast = 0;
			}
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
			self.append_output("ccu-lsp process exited");
			kit::Toast exited_toast = {
				.title = "C3 language server exited",
				.description = "ccu-lsp stopped unexpectedly",
				.kind = ERROR,
				.duration = kit::TOAST_FOREVER,
				.action = "Restart",
				.on_action = cx.handler(&Workspace.restart_lsp),
			};
			if (self.lsp.status_toast) {
				self.toaster.update(cx, self.lsp.status_toast, exited_toast);
				self.lsp.status_toast = 0;
			} else {
				self.toaster.show(cx, exited_toast);
			}
		case ERROR:
			logging::warn("ccu-lsp request %d error: %s", ev.request_id, ev.error_message);
			@pool() {
				self.append_output(string::tformat("ccu-lsp request %d error: %s", ev.request_id, ev.error_message));
			};
		case REFERENCES:
			if (ev.request_id == self.lsp.references_req_id) {
				self.handle_definition_locations(cx, ev.locations.array_view());
			}
		case RENAME:
			apply_rename_event(self, cx, ev);
		case CODE_ACTION:
			apply_code_action_event(self, cx, ev);
		case SIGNATURE_HELP:
			apply_signature_help_event(self, cx, ev);
		case STDERR:
			if (ev.line.len) {
				@pool() {
					self.append_output(string::tformat("[ccu-lsp] %s", ev.line));
				};
			}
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
		rebuild_diagnostic_uris(&self.lsp);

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
		tab.editor.notify(cx);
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
	sz idx = find_tab_by_id(self, self.lsp.completion_tab_id);
	if (idx < 0) return;
	Tab* active = &self.tabs[idx];
	active.editor.@change(cx ; ed) {
		sz caret = ed.caret();
		sz from = word_prefix_start(&ed.buffer.text, caret);
		if (ev.completions.len() > 0 && ev.completions[0].has_text_edit) {
			sz edit_from = lsp_position_to_offset(&ed.buffer.text, ev.completions[0].text_edit_range.start);
			from = math::clamp(edit_from, (sz)0, caret);
		}
		@pool() {
			String prefix = ed.buffer.text.copy(tmem, from, caret);
			String lower_prefix = prefix.to_lower_tcopy();
			List{kit::Completion} items;
			items.tinit();
			collect_matching_completions(ev.completions.array_view(), prefix, lower_prefix, &items);
			ed.show_completions(items.array_view(), from);
		};
	};
}

<* Map an LSP CompletionItemKind value (1..25) to a symbol-kind icon, or the zero Icon when unspecified. *>
fn Icon completion_kind_icon(int kind) {
	switch (kind) {
		case 1: return qbui::icon(Lucide.FILE_TEXT);
		case 2:
		case 3:
		case 4: return qbui::icon(Lucide.SQUARE_FUNCTION);
		case 5:
		case 10: return qbui::icon(Lucide.TAG);
		case 6: return qbui::icon(Lucide.VARIABLE);
		case 7:
		case 22: return qbui::icon(Lucide.BOX);
		case 8: return qbui::icon(Lucide.BRACES);
		case 9: return qbui::icon(Lucide.PACKAGE);
		case 11:
		case 12:
		case 20:
		case 21: return qbui::icon(Lucide.HASH);
		case 13: return qbui::icon(Lucide.LIST);
		case 14: return qbui::icon(Lucide.KEY);
		case 15: return qbui::icon(Lucide.BRACES);
		case 17: return qbui::icon(Lucide.FILE);
		case 18: return qbui::icon(Lucide.EXTERNAL_LINK);
		case 19: return qbui::icon(Lucide.FOLDER);
		case 25: return qbui::icon(Lucide.TYPE);
		default: return { };
	}
}

<* Normalize whitespace in an LSP completion detail signature to a single line in `allocator`. *>
fn String format_completion_detail(Allocator allocator, String raw) {
	String trimmed = raw.trim();
	if (!trimmed.len) return "";
	DString out;
	out.init(allocator);
	bool prev_space = false;
	sz i = 0;
	while (i < trimmed.len) {
		char c = trimmed[i];
		if (c == '\r' || c == '\n' || c == '\t' || c == ' ') {
			if (!prev_space && out.len() > 0) {
				out.append_char(' ');
				prev_space = true;
			}
			i++;
			continue;
		}
		prev_space = false;
		sz next = next_utf8_char_end(trimmed, i);
		out.append(trimmed[i:next - i]);
		i = next;
	}
	String result = out.str_view().trim_right(" ").copy(allocator);
	out.free();
	return result;
}

fn void collect_matching_completions(
	lsp::CompletionItem[] src,
	String prefix,
	String lower_prefix,
	List{kit::Completion}* out
) @private {
	sz limit = kit::COMPLETION_LIMIT;
	for (int pass = 0; pass < 3 && out.len() < limit; pass++) {
		List{lsp::CompletionItem*} bucket;
		bucket.tinit();
		foreach (&ci : src) {
			if (completion_matches_pass(ci.label, prefix, lower_prefix, pass)) bucket.push(ci);
		}
		if (bucket.len() > 1) {
			quicksort(bucket.array_view(), &compare_completion_items);
		}
		foreach (ci : bucket) {
			if (out.len() >= limit) break;
			String detail = format_completion_detail(tmem, ci.detail);
			if (has_completion_entry(out, ci.label, detail)) continue;
			String insert_text = ci.has_text_edit ? ci.text_edit_new_text : ci.insert_text;
			out.push(
				{
					.label = ci.label,
					.detail = detail,
					.insert = insert_text,
					.icon = completion_kind_icon(ci.kind),
				}
			);
		}
		if (!prefix.len) break;
	}
}

fn int compare_completion_items(lsp::CompletionItem* a, lsp::CompletionItem* b) @private {
	if (a.label.len != b.label.len) return a.label.len < b.label.len ? -1 : 1;
	int cmp = a.label.compare_to_ignore_case(b.label);
	return cmp != 0 ? cmp : a.label.compare_to(b.label);
}

fn bool has_completion_entry(List{kit::Completion}* list, String label, String detail) @private {
	foreach (&item : *list) {
		if (item.label == label && item.detail == detail) return true;
	}
	return false;
}

fn bool completion_matches_pass(String label, String prefix, String lower_prefix, int pass) @private {
	if (!prefix.len) return pass == 0;
	if (pass == 0) return label.starts_with(prefix);
	String low = label.to_lower_tcopy();
	if (pass == 1) return !label.starts_with(prefix) && low.starts_with(lower_prefix);
	return !low.starts_with(lower_prefix) && low.contains(lower_prefix);
}

fn void apply_definition_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.definition_req_id) return;
	self.handle_definition_locations(cx, ev.locations.array_view());
}

fn void apply_hover_event(Workspace* self, Cx* cx, lsp::LspEvent* ev) @private {
	if (ev.request_id != self.lsp.hover_req_id) return;
	sz idx = find_tab_by_id(self, self.lsp.hover_tab_id);
	if (idx < 0) return;
	Tab* active = &self.tabs[idx];
	Theme* t = cx.theme();
	syntax::SyntaxPalette palette = self.settings ? self.settings.syntax_palette(t) : syntax_palette(t);
	active.editor.@change(cx ; ed) {
		@pool() {
			List{TextRun} runs;
			runs.tinit();
			String formatted = format_hover_styled(tmem, ev.hover.contents, self.font, t, self.syntax, &palette, &runs);
			ed.show_hover(formatted, runs.array_view());
		};
	};
}

<*
 Format an LSP Markdown hover string into display text plus sorted `TextRun`s: fenced code blocks render in `code_font`
 with C3 tree-sitter syntax colors, and prose lines render in the UI font.
*>
fn String format_hover_styled(
	Allocator allocator,
	String markdown,
	FontId code_font,
	Theme* theme,
	syntax::SyntaxEngine* engine,
	syntax::SyntaxPalette* palette,
	List{TextRun}* runs_out
) {
	String trimmed = markdown.trim();
	if (!trimmed.len) return "";
	DString out;
	out.init(allocator);
	sz pos = 0;
	sz lines = 0;
	bool prev_blank = false;
	bool truncated = false;
	bool in_code = false;
	bool c3_code = false;

	while (pos < trimmed.len) {
		sz nl = pos;
		while (nl < trimmed.len && trimmed[nl] != '\n') nl++;
		String line = trimmed[pos:nl - pos].trim_right("\r");
		pos = nl < trimmed.len ? nl + 1 : trimmed.len;
		String line_trim = line.trim();
		if (line_trim.starts_with("```")) {
			if (!in_code) {
				in_code = true;
				String lang = line_trim[3..].trim();
				c3_code = !lang.len || lang == "c3" || lang == "c";
			} else {
				in_code = false;
				c3_code = false;
			}
			continue;
		}
		if (!line_trim.len) {
			if (!out.len() || prev_blank) continue;
			prev_blank = true;
			out.append_char('\n');
			continue;
		}
		if (lines >= MAX_HOVER_LINES) {
			truncated = true;
			break;
		}
		prev_blank = false;
		if (out.len() && out.str_view()[^1] != '\n') out.append_char('\n');
		sz line_start = out.len();
		append_clamped_line(&out, line, MAX_HOVER_LINE_CHARS);
		sz line_end = out.len();
		if (in_code && line_end > line_start) {
			if (code_font) {
				qbui::overlay_run(runs_out, { .start = line_start, .end = line_end, .font = code_font });
			}
			if (c3_code && engine && palette) {
				@pool() {
					String code_line = out.str_view()[line_start..line_end - 1];
					rope::Buffer tmp_buf = rope::buffer(tmem, code_line);
					syntax::SyntaxTree tmp_tree;
					tmp_tree.init(tmem, C3);
					defer tmp_tree.free();
					tmp_tree.parse(engine, code_line);
					List{TextRun} line_runs;
					line_runs.tinit();
					tmp_tree.highlight_line(engine, &tmp_buf.text, 0, palette, &line_runs);
					foreach (r : line_runs) {
						sz a = line_start + r.start;
						sz b = line_start + r.end;
						if (b > line_end) b = line_end;
						if (b > a && r.color.a) {
							qbui::overlay_run(runs_out, { .start = a, .end = b, .color = r.color });
						}
					}
				};
			}
		} else if (!in_code && theme && line_end > line_start) {
			qbui::overlay_run(runs_out, { .start = line_start, .end = line_end, .color = theme.muted });
		}
		lines++;
	}
	if (truncated) out.append("\n…");
	String result = out.str_view().copy(allocator);
	out.free();
	return result;
}

fn void append_clamped_line(DString* out, String line, sz max_chars) @private {
	sz chars = 0;
	sz i = 0;
	while (i < line.len && chars < max_chars) {
		i = next_utf8_char_end(line, i);
		chars++;
	}
	out.append(line[:i]);
	if (i < line.len) out.append("…");
}

fn void jump_tab_to_position(Workspace* self, Cx* cx, Tab* tab, lsp::Position pos) @private {
	tab.editor.@change(cx ; kit::Editor* ed) {
		sz offset = lsp_position_to_offset(&ed.buffer.text, pos);
		ed.select(offset, offset);
	};
	cx.focus(tab.editor);
}

fn void clear_diagnostic_map(HashMap{String, List{lsp::Diagnostic}}* map) @private {
	map.@each(; String k, List{lsp::Diagnostic} list) {
		foreach (&d : list) d.free(mem);
		list.free();
	};
	map.clear();
}

fn void clear_diagnostic_uris(List{String}* uris) @private {
	foreach (u : *uris) u.free(mem);
	uris.clear();
}

fn void rebuild_diagnostic_uris(LspState* lsp) @private {
	clear_diagnostic_uris(&lsp.diagnostic_uris);
	lsp.diagnostics.@each(; String uri, List{lsp::Diagnostic} list) {
		if (list.len() > 0) lsp.diagnostic_uris.push(uri.copy(mem));
	};
	if (lsp.diagnostic_uris.len() > 1) {
		quicksort(lsp.diagnostic_uris.array_view(), fn int (String a, String b) => a.compare_to(b));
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

fn void workspace_editor_marker(void* data, Cx* cx, sz row) @private {
	TabSyntax* state = data;
	if (!state) return;
	Theme* t = cx.theme();
	GitLineState git_state = git_line_state_at(&state.git_marks, row);
	lsp::Diagnostic* diag = state.diagnostics.len() ? first_diagnostic_in_list(&state.diagnostics, row) : null;
	if (git_state == NONE && !diag) return;

	cx.@div(
		{
			.flex = ROW,
			.align = CENTER,
			.w = DIAGNOSTIC_GUTTER_WIDTH,
			.h = DIAGNOSTIC_GUTTER_WIDTH,
		}
	) {
		if (git_state != NONE) {
			Color gc = git_state == ADDED ? t.success : (git_state == MODIFIED ? t.warning : t.danger);
			cx.box({ .w = 2, .h = DIAGNOSTIC_GUTTER_WIDTH - 4, .rounded = 1, .bg = gc });
		}
		if (diag) {
			Color color = diagnostic_color(t, diag.severity);
			Lucide icon = diagnostic_icon(diag.severity);
			Style mark_style = {
				.grow = 1,
				.h = DIAGNOSTIC_GUTTER_WIDTH,
				.align = CENTER,
				.justify = CENTER,
				.cursor = POINTER,
			};
			String tip = diag.message.len ? diag.message : "Diagnostic";
			kit::@tooltip(cx, tip, mark_style, side: RIGHT) {
				if (state.workspace.generation) {
					cx.@div(
						{ .grow = 1, .h = DIAGNOSTIC_GUTTER_WIDTH, .align = CENTER, .justify = CENTER },
						cx.on_click(state.workspace, &Workspace.focus_diagnostic_line, (usz)row)
					) {
						cx.icon(icon, { .w = 11, .color = color });
					};
				} else {
					cx.icon(icon, { .w = 11, .color = color });
				}
			};
		}
	};
}

fn void overlay_diagnostic_runs(
	List{lsp::Diagnostic}* diags,
	Theme* theme,
	sz row,
	String line,
	List{TextRun}* runs
) @private {
	if (!diags || !diags.len() || !line.len) return;
	foreach (&d : *diags) {
		if (row < d.range.start.line || row > d.range.end.line) continue;
		sz a = d.range.start.line == row ? lsp::utf16_col_to_byte(line, d.range.start.character) : 0;
		sz b = d.range.end.line == row ? lsp::utf16_col_to_byte(line, d.range.end.character) : line.len;
		if (a >= line.len) a = prev_utf8_char_start(line, line.len);
		if (b <= a) b = next_utf8_char_end(line, a);
		if (b <= a) continue;
		Color color = diagnostic_color(theme, d.severity);
		qbui::overlay_run(runs, { .start = a, .end = b, .wavy = true, .underline_color = color });
	}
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

fn Lucide diagnostic_icon(lsp::DiagnosticSeverity sev) @private {
	switch (sev) {
		case ERROR: return Lucide.CIRCLE_X;
		case WARNING: return Lucide.TRIANGLE_ALERT;
		case INFORMATION: return Lucide.INFO;
		case HINT: return Lucide.INFO;
	}
}
