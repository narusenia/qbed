// Task runner (c3fmt / c3ro build / c3ro test), virtualized Output panel with clickable error links, Problems filter,
// tab QoL commands, and streaming Git branch, file status, and diff gutter support via `Cx.run_process`.
module qbed;
import qbui::kit::lsp, qbed::logging, qbed::syntax, qbui, qbui::entity, qbui::kit, qbui::kit::headless, rope, std::collections::list, std::collections::map, std::io::file, std::io::path, std::math;

<* Maximum output lines kept in the Output panel ring buffer. *>
const sz MAX_OUTPUT_LINES = 2000;

<* Height of one line row in the virtualized Output panel, in logical pixels. *>
const float OUTPUT_ROW_HEIGHT = 18;

<* Filter mode for the Problems dock panel. *>
enum ProblemsFilter {
	ALL,
	ERRORS_ONLY,
	ACTIVE_FILE,
}

<* Per-line Git diff state shown in the editor gutter. *>
enum GitLineState {
	NONE,
	ADDED,
	MODIFIED,
	DELETED,
}

<* One line-level Git diff indicator in an open file. *>
struct GitLineMark {
	sz line; // 0-based line number
	GitLineState kind;
}

<* File-level Git working-tree status used by `FileTree.decor_of`. *>
enum GitFileStatus : (String badge) {
	CLEAN { "" },
	MODIFIED { "M" },
	ADDED { "A" },
	UNTRACKED { "U" },
	DELETED { "D" },
	RENAMED { "R" },
}

<* Workspace state for streaming child-process tasks and Git status. *>
struct GitTasksState {
	bool git_enabled;
	ProcessId task_proc;
	bool task_running;
	String task_title;
	String task_reload_path;
	ProcessId git_branch_proc;
	String git_branch; // heap-owned current branch name, empty when not a Git repo
	String git_branch_pending;
	ProcessId git_diff_proc;
	String git_diff_path;
	DString git_diff_buf;
	ProcessId git_status_proc;
	HashMap{String, GitFileStatus} file_statuses; // keyed by canonical file path
	HashMap{String, GitFileStatus} file_statuses_pending;
	Color git_color_modified;
	Color git_color_added;
	Color git_color_deleted;
	Color git_color_renamed;
	ProblemsFilter problems_filter;
}

<* Initialize maps and buffers owned by `self`. *>
fn void GitTasksState.init(&self, bool git_enabled) {
	*self = { .git_enabled = git_enabled };
	self.git_diff_buf.init(mem);
	self.file_statuses.init(mem);
	self.file_statuses_pending.init(mem);
}

<* Free all heap strings, buffers, and maps owned by `self`. *>
fn void GitTasksState.free(&self) {
	if (self.task_title.ptr) self.task_title.free(mem);
	if (self.task_reload_path.ptr) self.task_reload_path.free(mem);
	if (self.git_branch.ptr) self.git_branch.free(mem);
	if (self.git_branch_pending.ptr) self.git_branch_pending.free(mem);
	if (self.git_diff_path.ptr) self.git_diff_path.free(mem);
	self.git_diff_buf.free();
	self.file_statuses.free();
	self.file_statuses_pending.free();
	*self = { };
}

<*
 Parse one line of `git status --porcelain` (such as ` M src/main.c3`, `?? new.c3`, or `R  old.c3 -> new.c3`) into
 `rel_path_out` (slice into `line`) and `status_out`. Returns false for empty or malformed lines.
*>
fn bool parse_git_porcelain_line(String line, String* rel_path_out, GitFileStatus* status_out) {
	if (line.len < 4) return false;
	char x = line[0];
	char y = line[1];
	if (line[2] != ' ') return false;
	String rest = line[3..].trim();
	if (!rest.len) return false;
	if (try arrow = rest.index_of(" -> ")) {
		rest = rest[arrow + 4..].trim();
	}
	if (rest.len >= 2 && rest[0] == '"' && rest[^1] == '"') {
		rest = rest[1..^2];
	}
	if (!rest.len) return false;

	GitFileStatus st = CLEAN;
	if (x == '?' && y == '?') {
		st = UNTRACKED;
	} else if (x == 'R' || y == 'R') {
		st = RENAMED;
	} else if (x == 'A' || y == 'A') {
		st = ADDED;
	} else if (x == 'D' || y == 'D') {
		st = DELETED;
	} else if (x == 'M' || y == 'M' || x == 'U' || y == 'U') {
		st = MODIFIED;
	} else {
		return false;
	}
	*rel_path_out = rest;
	*status_out = st;
	return true;
}

<*
 Parse unified diff hunk headers (`@@ -old_start[,old_count] +new_start[,new_count] @@`) from `git diff -U0` into
 line-level `GitLineMark` entries in `out` (cleared first).
*>
fn void parse_unified_diff_hunks(String diff_output, List{GitLineMark}* out) {
	out.clear();
	sz pos = 0;
	while (pos < diff_output.len) {
		sz nl = pos;
		while (nl < diff_output.len && diff_output[nl] != '\n') nl++;
		String line = diff_output[pos:nl - pos].trim_right("\r");
		pos = nl < diff_output.len ? nl + 1 : diff_output.len;
		if (!line.starts_with("@@ -")) continue;
		sz plus_pos = 0;
		if (try idx = line.index_of(" +")) {
			plus_pos = idx;
		} else {
			continue;
		}
		String old_spec = line[4:plus_pos - 4];
		sz end_hdr = plus_pos + 2;
		while (end_hdr < line.len && line[end_hdr] != ' ') end_hdr++;
		String new_spec = line[plus_pos + 2:end_hdr - (plus_pos + 2)];

		sz old_start = 0;
		sz old_count = 1;
		sz new_start = 0;
		sz new_count = 1;
		if (!parse_hunk_range(old_spec, &old_start, &old_count)) continue;
		if (!parse_hunk_range(new_spec, &new_start, &new_count)) continue;

		if (old_count == 0 && new_count > 0) {
			for (sz i = 0; i < new_count; i++) {
				if (new_start + i > 0) out.push({ .line = new_start - 1 + i, .kind = ADDED });
			}
		} else if (new_count == 0) {
			sz at = new_start > 0 ? new_start - 1 : 0;
			out.push({ .line = at, .kind = DELETED });
		} else {
			sz mod = math::min(old_count, new_count);
			for (sz i = 0; i < mod; i++) {
				if (new_start + i > 0) out.push({ .line = new_start - 1 + i, .kind = MODIFIED });
			}
			for (sz i = mod; i < new_count; i++) {
				if (new_start + i > 0) out.push({ .line = new_start - 1 + i, .kind = ADDED });
			}
		}
	}
}

<*
 Extract a `file:line[:col]` source location from a compiler or test output line (such as `src/main.c3:42:10` or
 `(src/main.c3:42)`). Returns true and writes a view of `line` into `path_out` (1-based line and column) on match.
*>
fn bool parse_output_location(String line, String* path_out, sz* line_out, sz* col_out) {
	sz n = line.len;
	for (sz i = 0; i < n; i++) {
		if (line[i] != ':') continue;
		sz d_start = i + 1;
		sz d_end = d_start;
		while (d_end < n && line[d_end] >= '0' && line[d_end] <= '9') d_end++;
		if (d_end == d_start) continue;
		long? ln = line[d_start:d_end - d_start].to_long();
		if (catch ln) continue;
		if (ln <= 0) continue;

		sz p_start = i;
		while (p_start > 0 && is_path_token_char(line[p_start - 1])) p_start--;
		if (p_start == i) continue;
		String candidate = line[p_start:i - p_start];
		if (!candidate.contains(".") || candidate.starts_with("//") || candidate.starts_with("http")) continue;
		if (d_end < n && line[d_end] == '/') continue;

		long col = 1;
		if (d_end < n && line[d_end] == ':') {
			sz c_start = d_end + 1;
			sz c_end = c_start;
			while (c_end < n && line[c_end] >= '0' && line[c_end] <= '9') c_end++;
			if (c_end > c_start) {
				if (try parsed_col = line[c_start:c_end - c_start].to_long() && parsed_col > 0) col = parsed_col;
			}
		}
		*path_out = candidate;
		*line_out = (sz)ln;
		*col_out = (sz)col;
		return true;
	}
	return false;
}

<* Return the Git diff state on 0-based `line` inside `marks`, or `NONE`. *>
fn GitLineState git_line_state_at(List{GitLineMark}* marks, sz line) {
	if (!marks || !marks.len()) return NONE;
	foreach (&m : *marks) {
		if (m.line == line) return m.kind;
	}
	return NONE;
}

<* Clear all lines in the Output panel log. *>
fn void Workspace.clear_output(&self, Cx* cx) {
	foreach (s : self.output_lines) {
		if (s.ptr) s.free(mem);
	}
	self.output_lines.clear();
	self.output.clear();
	self.output_scroll = { };
}

<* Stop the currently running background task, if any. *>
fn void Workspace.stop_running_task(&self, Cx* cx) {
	if (!(ulong)self.tasks.task_proc) return;
	cx.end_process(self.tasks.task_proc);
	self.tasks.task_proc = (ProcessId)0;
	self.tasks.task_running = false;
	self.append_output("Task stopped");
	self.set_status("Task stopped");
}

<* Set the Problems panel filter mode. *>
fn void Workspace.set_problems_filter(&self, Cx* cx, ProblemsFilter filter) {
	self.tasks.problems_filter = filter;
}

<* Save every modified open tab (prompting for untitled tabs), reporting how many files were written. *>
fn void Workspace.save_all(&self, Cx* cx) {
	if (self.pending != NONE) return;
	sz saved = 0;
	for (sz i = 0; i < self.tabs.len(); i++) {
		if (!self.tabs[i].editor.get(cx)!!.modified()) continue;
		if (write_tab(self, cx, i, false)) saved++;
	}
	@pool() {
		if (saved > 0) {
			self.set_status(string::tformat("Saved %d %s", saved, saved == 1 ? "file" : "files"));
		} else {
			self.set_status("All files are up to date");
		}
	};
}

<* Close every unmodified tab other than the active tab. *>
fn void Workspace.close_other_tabs(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	close_tabs_except_id(self, cx, self.tabs[self.active].id);
}

fn void close_tabs_except_id(Workspace* self, Cx* cx, ulong keep_id) @private {
	sz skipped_dirty = 0;
	for (sz i = self.tabs.len() - 1; i >= 0; i--) {
		if (self.tabs[i].id == keep_id) continue;
		if (self.tabs[i].editor.get(cx)!!.modified()) {
			skipped_dirty++;
			continue;
		}
		remove_tab(self, cx, i);
	}
	if (skipped_dirty > 0) {
		@pool() {
			self.set_status(
				string::tformat("Kept %d modified %s open", skipped_dirty, skipped_dirty == 1 ? "tab" : "tabs")
			);
		};
	}
}

<* Close all unmodified open tabs; if modified tabs remain, leave them open and notify the user. *>
fn void Workspace.close_all_tabs(&self, Cx* cx) {
	if (self.pending != NONE) return;
	sz skipped_dirty = 0;
	for (sz i = self.tabs.len() - 1; i >= 0; i--) {
		if (self.tabs[i].editor.get(cx)!!.modified()) {
			skipped_dirty++;
			continue;
		}
		remove_tab(self, cx, i);
	}
	if (skipped_dirty > 0) {
		@pool() {
			self.set_status(
				string::tformat("Kept %d modified %s open", skipped_dirty, skipped_dirty == 1 ? "tab" : "tabs")
			);
		};
	}
}

<* Copy the active tab's workspace-relative path to the system clipboard. *>
fn void Workspace.copy_relative_path(&self, Cx* cx) {
	Tab* tab = self.active_tab();
	if (!tab || !tab.path.len) return;
	copy_tab_relative_path(self, cx, tab.path);
}

fn void copy_tab_relative_path(Workspace* self, Cx* cx, String tab_path) @private {
	if (!tab_path.len) return;
	String rel = display_path(tab_path, self.root_dir);
	cx.copy(rel);
	@pool() {
		self.set_status(string::tformat("Copied %s", rel));
	};
}

<* Open the context menu for the document tab right-clicked in `Workspace.dock` (`Dock.on_menu`). *>
fn void Workspace.dock_tab_menu(&self, Cx* cx) {
	if (self.pending != NONE) return;
	int panel = self.dock.get(cx)!!.menu_panel;
	sz idx = find_tab_by_dock_panel(self, panel);
	if (idx < 0) return;
	ulong tab_id = self.tabs[idx].id;
	bool has_path = self.tabs[idx].path.len > 0;
	cx.show_menu(
		{
			{
				.label = "Close",
				.on = cx.handler(&Workspace.tab_menu_close, tab_id),
				.icon = qbui::icon(Lucide.X),
			},
			{
				.label = "Close Other Tabs",
				.on = cx.handler(&Workspace.tab_menu_close_others, tab_id),
				.disabled = self.tabs.len() <= 1,
			},
			{
				.label = "Close All Tabs",
				.on = cx.handler(&Workspace.close_all_tabs),
			},
			{ },
			{
				.label = "Copy Relative Path",
				.on = cx.handler(&Workspace.tab_menu_copy_rel_path, tab_id),
				.disabled = !has_path,
				.icon = qbui::icon(Lucide.COPY),
			},
		}
	);
}

fn void Workspace.tab_menu_close(&self, Cx* cx, ulong tab_id) {
	if (self.pending != NONE) return;
	sz idx = find_tab_by_id(self, tab_id);
	if (idx >= 0) self.request_close_tab(cx, (usz)idx);
}

fn void Workspace.tab_menu_close_others(&self, Cx* cx, ulong tab_id) {
	if (self.pending != NONE) return;
	close_tabs_except_id(self, cx, tab_id);
}

fn void Workspace.tab_menu_copy_rel_path(&self, Cx* cx, ulong tab_id) {
	sz idx = find_tab_by_id(self, tab_id);
	if (idx < 0 || !self.tabs[idx].path.len) return;
	@pool() {
		copy_tab_relative_path(self, cx, self.tabs[idx].path.tcopy());
	};
}

<* Format the active saved C3 file via `c3fmt` in the background and reload it cleanly on success. *>
fn void Workspace.format_document(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	Tab* tab = self.active_tab();
	if (!tab || !tab.path.len) {
		self.set_status("Save the file before formatting", is_error: true);
		return;
	}
	if (tab.editor.get(cx)!!.modified()) {
		if (!write_tab(self, cx, self.active, false)) return;
	}
	@pool() {
		String[2] argv = { "c3fmt", tab.path };
		spawn_workspace_task(self, cx, "Format Document", argv[..], reload_path: tab.path);
	};
}

<* Run `c3ro -q test` in the background, streaming its output to the Output panel. *>
fn void Workspace.run_tests(&self, Cx* cx) {
	if (self.pending != NONE) return;
	String[3] argv = { "c3ro", "-q", "test" };
	spawn_workspace_task(self, cx, "Run Tests", argv[..]);
}

<* Run `c3ro -q build` in the background, streaming its output to the Output panel. *>
fn void Workspace.run_build(&self, Cx* cx) {
	if (self.pending != NONE) return;
	String[3] argv = { "c3ro", "-q", "build" };
	spawn_workspace_task(self, cx, "Build Project", argv[..]);
}

<* Jump to a clickable `file:line[:col]` location parsed from Output panel row `index`. *>
fn void Workspace.open_output_line(&self, Cx* cx, usz index) {
	if (self.pending != NONE || index >= (usz)self.output_lines.len()) return;
	String line = self.output_lines[(sz)index];
	String rel_or_abs;
	sz target_line = 0;
	sz target_col = 0;
	if (!parse_output_location(line, &rel_or_abs, &target_line, &target_col)) return;
	@pool() {
		String target = rel_or_abs;
		if (!file::exists(target) && self.root_dir.len) {
			if (try base = path::tnew(self.root_dir)) {
				if (try joined = base.tappend(rel_or_abs) && file::exists((String)joined)) {
					target = (String)joined;
				}
			}
		}
		if (!file::exists(target)) return;
		record_nav_point(self, cx);
		if (!self.open_file(cx, target)) return;
		Tab* tab = self.active_tab();
		if (tab) {
			tab.editor.@change(cx ; kit::Editor* ed) {
				rope::Rope* r = &ed.buffer.text;
				sz lines = r.line_count();
				sz ln = math::clamp(target_line - 1, (sz)0, lines > 0 ? lines - 1 : 0);
				sz start = r.line_start(ln);
				sz end = line_end_offset(r, ln);
				sz off = utf8_column_offset(r, start, end, target_col - 1);
				ed.select(off, off);
			};
			cx.focus(tab.editor);
		}
	};
}

<* Kick off streaming Git branch, file status, and active-file diff refreshes via `Cx.run_process`. *>
fn void schedule_git_refresh(Workspace* self, Cx* cx) @private {
	if (!self.tasks.git_enabled || !self.root_dir.len) return;

	if ((ulong)self.tasks.git_branch_proc) cx.end_process(self.tasks.git_branch_proc);
	replace_string(&self.tasks.git_branch_pending, "");
	String[4] branch_argv = { "git", "rev-parse", "--abbrev-ref", "HEAD" };
	self.tasks.git_branch_proc = cx.run_process(
		{ .args = branch_argv[..], .cwd = self.root_dir },
		&Workspace.git_branch_output
	) ?? (ProcessId)0;

	if ((ulong)self.tasks.git_status_proc) cx.end_process(self.tasks.git_status_proc);
	self.tasks.file_statuses_pending.clear();
	String[4] status_argv = { "git", "status", "--porcelain", "-uall" };
	self.tasks.git_status_proc = cx.run_process(
		{ .args = status_argv[..], .cwd = self.root_dir },
		&Workspace.git_status_output
	) ?? (ProcessId)0;

	String active = self.active_path();
	if ((ulong)self.tasks.git_diff_proc) cx.end_process(self.tasks.git_diff_proc);
	self.tasks.git_diff_proc = (ProcessId)0;
	self.tasks.git_diff_buf.clear();
	replace_string(&self.tasks.git_diff_path, active);
	if (active.len) {
		String[5] diff_argv = { "git", "diff", "-U0", "--", active };
		self.tasks.git_diff_proc = cx.run_process(
			{ .args = diff_argv[..], .cwd = self.root_dir },
			&Workspace.git_diff_output
		) ?? (ProcessId)0;
	}
}

fn void spawn_workspace_task(Workspace* self, Cx* cx, String title, String[] argv, String reload_path = "") @private {
	if ((ulong)self.tasks.task_proc) cx.end_process(self.tasks.task_proc);
	self.tasks.task_proc = (ProcessId)0;
	self.tasks.task_running = true;
	replace_string(&self.tasks.task_title, title);
	replace_string(&self.tasks.task_reload_path, reload_path);

	if (!reload_path.len) {
		self.dock.@change(cx ; kit::Dock* d) {
			dock_show_panel(d, PANEL_OUTPUT);
		};
	}
	@pool() {
		self.append_output(string::tformat("$ %s", string::join(tmem, argv, " ")));
		self.set_status(string::tformat("Running %s…", title));
	};

	ProcessId? id = cx.run_process({ .args = argv, .cwd = self.root_dir }, &Workspace.task_output);
	if (catch err = id) {
		self.tasks.task_running = false;
		@pool() {
			String msg = string::tformat("%s failed to start", title);
			self.append_output(msg);
			self.set_status(msg, is_error: true);
			self.toaster.show(cx, { .title = msg, .kind = ERROR });
		};
		logging::error("cannot run task %s: %s", title, err);
		return;
	}
	self.tasks.task_proc = id;
}

<* Receive streamed lines and completion from a background workspace task or formatter. *>
fn void Workspace.task_output(&self, Cx* cx, ProcessOutput output) {
	if (output.id != self.tasks.task_proc) return cx.skip_render();
	switch (output.kind) {
		case STDOUT:
		case STDERR:
			self.append_output(output.text);
		case EXITED:
			self.tasks.task_proc = (ProcessId)0;
			self.tasks.task_running = false;
			@pool() {
				String title = self.tasks.task_title.len ? self.tasks.task_title.tcopy() : "Task";
				String reload_path = self.tasks.task_reload_path.tcopy();
				if (output.exit_code == 0) {
					if (reload_path.len) {
						sz idx = find_tab_by_canonical_path(self, reload_path);
						if (idx >= 0) (void)reload_tab_at(self, cx, idx, quiet: true);
					}
					String msg = string::tformat("%s succeeded", title);
					self.set_status(msg);
					self.toaster.show(cx, { .title = msg, .kind = SUCCESS, .duration = qbui::ms(2000) });
				} else {
					String msg = string::tformat("%s failed (exit %d)", title, output.exit_code);
					self.append_output(msg);
					self.set_status(msg, is_error: true);
					self.toaster.show(
						cx,
						{
							.title = msg,
							.kind = ERROR,
							.action = "Output",
							.on_action = cx.handler(&Workspace.show_output),
						}
					);
				}
			};
	}
}

<* Receive output from `git rev-parse --abbrev-ref HEAD`. *>
fn void Workspace.git_branch_output(&self, Cx* cx, ProcessOutput output) {
	if (output.id != self.tasks.git_branch_proc) return cx.skip_render();
	switch (output.kind) {
		case STDOUT:
			String trimmed = output.text.trim();
			if (trimmed.len && !self.tasks.git_branch_pending.len) {
				replace_string(&self.tasks.git_branch_pending, trimmed);
			}
			cx.skip_render();
		case STDERR:
			cx.skip_render();
		case EXITED:
			self.tasks.git_branch_proc = (ProcessId)0;
			if (output.exit_code == 0) {
				replace_string(&self.tasks.git_branch, self.tasks.git_branch_pending);
			} else {
				replace_string(&self.tasks.git_branch, "");
			}
			replace_string(&self.tasks.git_branch_pending, "");
	}
}

<* Receive output from `git status --porcelain -uall` and refresh file-tree Git decorations. *>
fn void Workspace.git_status_output(&self, Cx* cx, ProcessOutput output) {
	if (output.id != self.tasks.git_status_proc) return cx.skip_render();
	switch (output.kind) {
		case STDOUT:
			String rel;
			GitFileStatus st;
			if (parse_git_porcelain_line(output.text, &rel, &st) && self.root_dir.len) {
				@pool() {
					if (try base = path::tnew(self.root_dir)) {
						if (try full = base.tappend(rel)) {
							self.tasks.file_statuses_pending.set(canonical_file_key(tmem, (String)full), st);
						}
					}
				};
			}
			cx.skip_render();
		case STDERR:
			cx.skip_render();
		case EXITED:
			self.tasks.git_status_proc = (ProcessId)0;
			self.tasks.file_statuses.clear();
			if (output.exit_code == 0) {
				self.tasks.file_statuses_pending.@each(; String k, GitFileStatus v) {
					self.tasks.file_statuses.set(k, v);
				};
			}
			self.tasks.file_statuses_pending.clear();
			self.tree.notify(cx);
	}
}

<* Receive output from `git diff -U0` for the active file and update its gutter marks. *>
fn void Workspace.git_diff_output(&self, Cx* cx, ProcessOutput output) {
	if (output.id != self.tasks.git_diff_proc) return cx.skip_render();
	switch (output.kind) {
		case STDOUT:
			self.tasks.git_diff_buf.append_string(output.text);
			self.tasks.git_diff_buf.append_char('\n');
			cx.skip_render();
		case STDERR:
			cx.skip_render();
		case EXITED:
			self.tasks.git_diff_proc = (ProcessId)0;
			if (output.exit_code == 0 && self.tasks.git_diff_path.len) {
				sz idx = find_tab_by_canonical_path(self, self.tasks.git_diff_path);
				if (idx >= 0 && self.tabs[idx].syntax) {
					parse_unified_diff_hunks(self.tasks.git_diff_buf.str_view(), &self.tabs[idx].syntax.git_marks);
					self.tabs[idx].editor.notify(cx);
				}
			}
			self.tasks.git_diff_buf.clear();
	}
}

fn void append_output_lines(Workspace* self, String text) @private {
	if (!text.len) return;
	sz pos = 0;
	while (pos <= text.len) {
		sz nl = pos;
		while (nl < text.len && text[nl] != '\n') nl++;
		String line = text[pos:nl - pos].trim_right("\r");
		if (nl < text.len || line.len > 0) {
			if (self.output_lines.len() >= MAX_OUTPUT_LINES) {
				if (self.output_lines[0].ptr) self.output_lines[0].free(mem);
				self.output_lines.remove_at(0);
			}
			self.output_lines.push(line.copy(mem));
		}
		if (nl >= text.len) break;
		pos = nl + 1;
	}
}

fn void render_virtualized_output_panel(Workspace* self, Cx* cx, Theme* t) @private {
	cx.@div({ .flex = COLUMN, .grow = 1, .bg = t.background }) {
		cx.@div(
			{
				.flex = ROW,
				.align = CENTER,
				.justify = SPACE_BETWEEN,
				.px = t.space * 3,
				.py = t.space,
				.bg = t.surface,
			}
		) {
			cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 1.5f }) {
				kit::button(cx, "Run Tests", cx.on_click(&Workspace.run_tests), GHOST, icon: qbui::icon(Lucide.PLAY));
				kit::button(cx, "Build", cx.on_click(&Workspace.run_build), GHOST);
				if (self.tasks.task_running) {
					kit::button(cx, "Stop", cx.on_click(&Workspace.stop_running_task), GHOST);
					cx.text("Running…", { .color = t.primary, .font_size = t.font_size.sm, .nowrap = true });
				}
			};
			cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2 }) {
				cx.textf(
					"%d lines",
					self.output_lines.len(),
					style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
				);
				kit::button(cx, "Clear", cx.on_click(&Workspace.clear_output), GHOST);
			};
		};
		cx.box({ .h = 1, .bg = t.border });
		// shortcut: qbui gap Cx.@div does not defer self.close(), remove when qbui has it
		// Never `return` early inside `cx.@div`; keep branches inside if/else so `cx.close()` always runs.
		if (!self.output_lines.len()) {
			cx.text(
				"No output yet.",
				{ .px = t.space * 3, .py = t.space * 2, .color = t.muted, .font_size = t.font_size.sm }
			);
		} else {
			Style list_style = {
				.flex = COLUMN,
				.grow = 1,
				.bg = t.background,
				.py = t.space,
				.scroll = &self.output_scroll,
				.scroll_bar = { .width = 5, .color = t.muted.alpha(72), .mode = AUTO_HIDE },
			};
			cx.@uniform_list(&self.output_scroll, self.output_lines.len(), OUTPUT_ROW_HEIGHT, list_style ; sz idx) {
				String line = self.output_lines[idx];
				String loc_path;
				sz loc_line = 0;
				sz loc_col = 0;
				bool clickable = parse_output_location(line, &loc_path, &loc_line, &loc_col);
				if (clickable) {
					cx.@div(
						{
							.flex = ROW,
							.align = CENTER,
							.h = OUTPUT_ROW_HEIGHT,
							.px = t.space * 3,
							.hover = { .bg = t.hover },
							.cursor = POINTER,
						},
						cx.on_click(&Workspace.open_output_line, (usz)idx)
					) {
						cx.text(
							line,
							{
								.font = self.font,
								.color = t.primary,
								.font_size = t.font_size.sm,
								.ellipsis = true,
								.grow = 1,
							}
						);
					};
				} else {
					cx.@div({ .flex = ROW, .align = CENTER, .h = OUTPUT_ROW_HEIGHT, .px = t.space * 3 }) {
						cx.text(
							line,
							{
								.font = self.font,
								.color = t.muted,
								.font_size = t.font_size.sm,
								.ellipsis = true,
								.grow = 1,
							}
						);
					};
				}
			};
		}
	};
}

fn bool parse_hunk_range(String spec, sz* start_out, sz* count_out) @private {
	String start_s = spec;
	String count_s = "";
	if (try comma = spec.index_of_char(',')) {
		start_s = spec[:comma];
		count_s = spec[comma + 1..];
	}
	long? st = start_s.to_long();
	if (catch st) return false;
	long cnt = 1;
	if (count_s.len) {
		long? c = count_s.to_long();
		if (catch c) return false;
		cnt = c;
	}
	*start_out = (sz)st;
	*count_out = (sz)cnt;
	return true;
}

fn bool is_path_token_char(char c) @private {
	return c.is_alnum() || c == '/' || c == '\\' || c == '.' || c == '_' || c == '-';
}
