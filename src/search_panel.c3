// Workspace-wide project text search (Cmd/Ctrl+Shift+F): background file scanner and virtualized results panel.
module qbed;
import qbed::logging, qbui, qbui::entity, qbui::kit, qbui::kit::headless, rope, std::collections::list, std::core::mem::allocators, std::io::file, std::io::path, std::math, std::sort;

<* Maximum number of matches collected by one workspace-wide search before truncating. *>
const sz MAX_SEARCH_RESULTS = 500;

<* Maximum single file size in bytes scanned by workspace-wide search (2 MiB). *>
const long MAX_SEARCH_FILE_BYTES = 2 << 20;

<* Height of one result row in the Search panel, in logical pixels. *>
const float SEARCH_ROW_HEIGHT = 24;

<* Maximum preview characters kept per matching line in the Search panel. *>
const sz MAX_SEARCH_PREVIEW_LEN = 160;

<* One matching line found by workspace-wide search; all strings are heap-owned by the list's allocator. *>
struct SearchMatch {
	String full_path;
	String rel_path;
	sz line; // 0-based line index in the file
	sz col_byte; // byte offset of the match within the original line
	sz match_len; // byte length of the match
	String preview; // trimmed line preview shown in the Search panel
	sz preview_match_start; // byte offset of the match inside `preview`
	sz preview_match_end; // byte end of the match inside `preview`
}

<* Background search job passed to `cx.spawn`; strings are allocated in `LibcAllocator`. *>
struct ProjectSearchJob {
	ulong gen;
	String root_dir;
	String query;
	String path_filter;
	bool case_sensitive;
	bool whole_word;
}

<* Background search reply delivered via `WorkspaceMsg`; owned by `LibcAllocator`. *>
struct ProjectSearchResult {
	ulong gen;
	List{SearchMatch} matches;
	sz files_with_matches;
	bool truncated;
}

<* Workspace state for the Search dock panel. *>
struct ProjectSearchState {
	entity::Handle{kit::TextField} input;
	entity::Handle{kit::TextField} filter_input;
	entity::Handle{kit::TextField} replace_input;
	List{SearchMatch} matches;
	Scroll scroll;
	ulong gen; // monotonic counter discarding stale worker results
	bool searching;
	bool replace_open;
	bool case_sensitive;
	bool whole_word;
	sz files_with_matches;
	bool truncated;
	String last_query; // heap copy of the query that produced `matches`
}

<* Free heap strings inside `matches` allocated with `allocator` and clear the list. *>
fn void free_search_matches(List{SearchMatch}* matches, Allocator allocator) {
	foreach (&m : *matches) {
		if (m.full_path.ptr) m.full_path.free(allocator);
		if (m.rel_path.ptr) m.rel_path.free(allocator);
		if (m.preview.ptr) m.preview.free(allocator);
	}
	matches.clear();
}

<* Free a `ProjectSearchResult` allocated on the worker thread via `LibcAllocator`. *>
fn void free_project_search_result(ProjectSearchResult* res) {
	if (!res) return;
	LibcAllocator libc_alloc;
	free_search_matches(&res.matches, &libc_alloc);
	res.matches.free();
	alloc::free(&libc_alloc, res);
}

<* Free all heap memory owned by `self`. *>
fn void ProjectSearchState.free(&self) {
	free_search_matches(&self.matches, mem);
	self.matches.free();
	if (self.last_query.ptr) self.last_query.free(mem);
	*self = { };
}

<*
 Return whether relative path `rel_path` matches a comma/space-separated `filter` string of include tokens and
 `!exclude` tokens (supporting `*` wildcards or case-insensitive substring matching). Empty filter matches all paths.
*>
fn bool match_path_filter(String rel_path, String filter) {
	if (!filter.len) return true;
	bool has_include = false;
	bool matched_include = false;

	sz i = 0;
	while (i < filter.len) {
		while (i < filter.len && (filter[i] == ' ' || filter[i] == '\t' || filter[i] == ',')) i++;
		if (i >= filter.len) break;
		sz start = i;
		while (i < filter.len && filter[i] != ' ' && filter[i] != '\t' && filter[i] != ',') i++;
		String tok = filter[start..i - 1];
		if (!tok.len) continue;
		bool negate = tok[0] == '!';
		if (negate) tok = tok[1..];
		if (!tok.len) continue;
		bool hit = path_token_matches(rel_path, tok);
		if (negate) {
			if (hit) return false;
		} else {
			has_include = true;
			if (hit) matched_include = true;
		}
	}
	return !has_include || matched_include;
}

fn bool path_token_matches(String path, String pattern) @private {
	bool has_star = false;
	foreach (c : pattern) {
		if (c == '*') {
			has_star = true;
			break;
		}
	}
	if (!has_star) {
		if (pattern.len > path.len) return false;
		for (sz i = 0; i + pattern.len <= path.len; i++) {
			bool eq = true;
			for (sz j = 0; j < pattern.len; j++) {
				char a = path[i + j];
				char b = pattern[j];
				if (a == '\\') a = '/';
				if (b == '\\') b = '/';
				if (a >= 'A' && a <= 'Z') a += 32;
				if (b >= 'A' && b <= 'Z') b += 32;
				if (a != b) {
					eq = false;
					break;
				}
			}
			if (eq) return true;
		}
		return false;
	}
	// Wildcard glob match (`*` matches any sequence of characters, case-insensitive).
	sz pi = 0;
	sz ti = 0;
	sz star_p = -1;
	sz star_t = 0;
	while (ti < path.len) {
		if (pi < pattern.len && pattern[pi] == '*') {
			star_p = pi++;
			star_t = ti;
		} else if (pi < pattern.len) {
			char a = path[ti];
			char b = pattern[pi];
			if (a == '\\') a = '/';
			if (b == '\\') b = '/';
			if (a >= 'A' && a <= 'Z') a += 32;
			if (b >= 'A' && b <= 'Z') b += 32;
			if (a == b) {
				pi++;
				ti++;
			} else if (star_p >= 0) {
				pi = star_p + 1;
				ti = ++star_t;
			} else {
				return false;
			}
		} else if (star_p >= 0) {
			pi = star_p + 1;
			ti = ++star_t;
		} else {
			return false;
		}
	}
	while (pi < pattern.len && pattern[pi] == '*') pi++;
	return pi == pattern.len;
}

<*
 Scan text files under `root_dir` for `query` (skipping `.git`, `build`, `out`, `node_modules`, `.DS_Store`, binary
 files and files larger than `MAX_SEARCH_FILE_BYTES`), appending up to `MAX_SEARCH_RESULTS` matches allocated in
 `allocator` into `out`.
*>
fn void search_workspace_files(
	Allocator allocator,
	String root_dir,
	String query,
	bool case_sensitive,
	bool whole_word,
	List{SearchMatch}* out,
	sz* files_with_matches_out = null,
	bool* truncated_out = null,
	String path_filter = ""
) {
	free_search_matches(out, allocator);
	if (files_with_matches_out) *files_with_matches_out = 0;
	if (truncated_out) *truncated_out = false;
	if (!root_dir.len || !query.len) return;

	List{WorkspaceFile} files;
	files.init(allocator);
	defer {
		foreach (&f : files) {
			if (f.full_path.ptr) f.full_path.free(allocator);
			if (f.rel_path.ptr) f.rel_path.free(allocator);
		}
		files.free();
	}
	collect_workspace_files_in(allocator, root_dir, &files);

	sz matched_files = 0;
	bool truncated = false;
	foreach (&f : files) {
		if (out.len() >= MAX_SEARCH_RESULTS) {
			truncated = true;
			break;
		}
		if (!match_path_filter(f.rel_path, path_filter)) continue;
		@pool() {
			if (try sz_bytes = file::get_size(f.full_path)) {
				if ((long)sz_bytes > MAX_SEARCH_FILE_BYTES) continue;
			}
			char[]? raw = file::load_temp(f.full_path);
			if (catch raw) continue;
			if (!raw.len || is_binary_data(raw)) continue;
			sz before = out.len();
			scan_file_matches(
				allocator,
				f.full_path,
				f.rel_path,
				(String)raw,
				query,
				case_sensitive,
				whole_word,
				out,
				&truncated
			);
			if (out.len() > before) matched_files++;
		};
	}
	if (files_with_matches_out) *files_with_matches_out = matched_files;
	if (truncated_out) *truncated_out = truncated;
}

<* Open the Search dock panel, seed any single-line editor selection, and focus its search input. *>
fn void Workspace.open_project_search(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.palette_open(cx)) close_palette(self, cx);
	self.settings_open = false;

	self.dock.@change(cx ; kit::Dock* d) {
		dock_show_panel(d, PANEL_SEARCH);
	};
	Tab* tab = self.active_tab();
	@pool() {
		String seed = tab ? single_line_selection(tab.editor.get(cx)!!) : "";
		self.search.input.@change(cx ; kit::TextField* tf) {
			if (seed.len) tf.set_text(seed);
			tf.act(cx, kit::TextAction.SELECT_ALL);
		};
		if (seed.len) self.run_project_search(cx);
	};
	cx.focus(self.search.input);
}

<* Toggle the Search dock panel's visibility. *>
fn void Workspace.toggle_search(&self, Cx* cx) {
	if (self.pending != NONE) return;
	bool was_showing = dock_panel_showing(self.dock.get(cx)!!, PANEL_SEARCH);
	self.dock.@change(cx ; kit::Dock* d) {
		dock_toggle_panel(d, PANEL_SEARCH);
	};
	if (!was_showing) cx.focus(self.search.input);
}

<* Toggle the Replace in Files row inside the Search dock panel. *>
fn void Workspace.toggle_search_replace_row(&self, Cx* cx) {
	self.search.replace_open = !self.search.replace_open;
	if (self.search.replace_open) {
		cx.focus(self.search.replace_input);
	} else {
		cx.focus(self.search.input);
	}
}

<* Toggle case sensitivity in Project Search and re-run if a query is active. *>
fn void Workspace.toggle_search_case(&self, Cx* cx) {
	self.search.case_sensitive = !self.search.case_sensitive;
	if (self.search.input.get(cx)!!.text().len) self.run_project_search(cx);
	cx.focus(self.search.input);
}

<* Toggle whole-word matching in Project Search and re-run if a query is active. *>
fn void Workspace.toggle_search_whole_word(&self, Cx* cx) {
	self.search.whole_word = !self.search.whole_word;
	if (self.search.input.get(cx)!!.text().len) self.run_project_search(cx);
	cx.focus(self.search.input);
}

<* Launch a background workspace search for the current text in `self.search.input`. *>
fn void Workspace.run_project_search(&self, Cx* cx) {
	if (self.pending != NONE) return;
	String query = self.search.input.get(cx)!!.text();
	self.search.gen++;
	replace_string(&self.search.last_query, query);
	if (!query.len || !self.root_dir.len) {
		free_search_matches(&self.search.matches, mem);
		self.search.searching = false;
		self.search.files_with_matches = 0;
		self.search.truncated = false;
		self.search.scroll = { };
		return;
	}
	String filter = self.search.filter_input.get(cx)!!.text();
	LibcAllocator libc_alloc;
	ProjectSearchJob job = {
		.gen = self.search.gen,
		.root_dir = self.root_dir.copy(&libc_alloc),
		.query = query.copy(&libc_alloc),
		.path_filter = filter.len ? filter.copy(&libc_alloc) : (String) { },
		.case_sensitive = self.search.case_sensitive,
		.whole_word = self.search.whole_word,
	};
	self.search.searching = true;
	if (catch err = cx.spawn(&project_search_task, job)) {
		job.root_dir.free(&libc_alloc);
		job.query.free(&libc_alloc);
		if (job.path_filter.ptr) job.path_filter.free(&libc_alloc);
		self.search.searching = false;
		logging::error("cannot spawn project search: %s", err);
	}
}

<*
 Replace all occurrences of `query` with `replacement` across matching workspace files on disk (respecting
 `case_sensitive`, `whole_word`, and `path_filter`), returning total replacements and writing modified file count
 to `files_changed_out`.
*>
fn sz replace_in_workspace_files(
	String root_dir,
	String query,
	String replacement,
	bool case_sensitive,
	bool whole_word,
	String path_filter = "",
	sz* files_changed_out = null
) {
	if (files_changed_out) *files_changed_out = 0;
	if (!root_dir.len || !query.len) return 0;

	List{WorkspaceFile} files;
	files.init(mem);
	defer {
		free_workspace_files(&files);
		files.free();
	}
	collect_workspace_files(root_dir, &files);

	sz total = 0;
	sz changed_files = 0;
	foreach (&f : files) {
		if (!match_path_filter(f.rel_path, path_filter)) continue;
		@pool() {
			if (try sz_bytes = file::get_size(f.full_path)) {
				if ((long)sz_bytes > MAX_SEARCH_FILE_BYTES) continue;
			}
			char[]? raw = file::load_temp(f.full_path);
			if (catch raw) continue;
			if (!raw.len || is_binary_data(raw)) continue;
			sz count = 0;
			String updated = replace_all_matches(
				tmem,
				(String)raw,
				query,
				replacement,
				case_sensitive,
				whole_word,
				&count
			);
			if (!count) continue;
			if (@ok(file::save(f.full_path, updated))) {
				total += count;
				changed_files++;
			}
		};
	}
	if (files_changed_out) *files_changed_out = changed_files;
	return total;
}

<* Replace all occurrences of the Project Search query across matching workspace files and sync open tabs. *>
fn void Workspace.replace_in_project(&self, Cx* cx) {
	if (self.pending != NONE || !self.root_dir.len) return;
	String query = self.search.input.get(cx)!!.text();
	if (!query.len) return;
	String replacement = self.search.replace_input.get(cx)!!.text();
	String filter = self.search.filter_input.get(cx)!!.text();

	sz total = 0;
	sz changed_files = 0;
	@pool() {
		// Replace on disk for every matching file not currently dirty in an open tab;
		// update dirty open tabs in memory (undoable) so unsaved edits are never clobbered.
		List{WorkspaceFile} files;
		files.init(mem);
		defer {
			free_workspace_files(&files);
			files.free();
		}
		collect_workspace_files(self.root_dir, &files);

		foreach (&f : files) {
			if (!match_path_filter(f.rel_path, filter)) continue;
			sz open_idx = find_tab_by_path(self, f.full_path);
			if (open_idx >= 0) {
				Tab* tab = &self.tabs[open_idx];
				kit::Editor* ed = tab.editor.get(cx)!!;
				if (ed.modified()) {
					sz count = 0;
					String updated = replace_all_matches(
						tmem,
						ed.text(tmem),
						query,
						replacement,
						self.search.case_sensitive,
						self.search.whole_word,
						&count
					);
					if (count > 0) {
						tab.editor.@change(cx ; kit::Editor* e) {
							sz old_caret = e.caret();
							replace_range_undoable(e, 0, e.buffer.text.len(), updated, keep_selection: false);
							sz clamped = math::min(old_caret, e.buffer.text.len());
							e.select(clamped, clamped);
						};
						lsp_on_editor_changed(self, cx, tab);
						total += count;
						changed_files++;
					}
					continue;
				}
			}

			if (try sz_bytes = file::get_size(f.full_path)) {
				if ((long)sz_bytes > MAX_SEARCH_FILE_BYTES) continue;
			}
			char[]? raw = file::load_temp(f.full_path);
			if (catch raw) continue;
			if (!raw.len || is_binary_data(raw)) continue;
			sz count = 0;
			String updated = replace_all_matches(
				tmem,
				(String)raw,
				query,
				replacement,
				self.search.case_sensitive,
				self.search.whole_word,
				&count
			);
			if (!count) continue;
			if (@ok(file::save(f.full_path, updated))) {
				total += count;
				changed_files++;
				if (open_idx >= 0) {
					Tab* tab = &self.tabs[open_idx];
					tab.editor.@change(cx ; kit::Editor* e) {
						sz old_caret = e.caret();
						e.set_text(updated);
						e.mark_saved();
						sz clamped = math::min(old_caret, e.buffer.text.len());
						e.select(clamped, clamped);
					};
					tab.disk_stamp = probe_file_stamp(tab.path);
					tab.disk_conflict = false;
					if (tab.syntax) tab.syntax.tree.dirty = true;
					lsp_tab_saved(self, cx, tab);
				}
			}
		}

		String msg = total ? string::tformat(
			"Replaced %d %s in %d %s",
			total,
			total == 1 ? "match" : "matches",
			changed_files,
			changed_files == 1 ? "file" : "files"
		)
			: "No matches to replace";
		self.set_status(msg);
		self.append_output(msg);
		if (total > 0) {
			self.toaster.show(
				cx,
				{
					.title = "Replace in Files",
					.description = msg,
					.kind = SUCCESS,
					.duration = qbui::ms(3000),
				}
			);
		}
	};
	self.run_project_search(cx);
}

<* Open the file for search match `index` and select the matched range in its editor. *>
fn void Workspace.open_search_match(&self, Cx* cx, usz index) {
	if (self.pending != NONE || index >= (usz)self.search.matches.len()) return;
	record_nav_point(self, cx);
	SearchMatch* m = &self.search.matches[(sz)index];
	sz target_line = m.line;
	sz col_byte = m.col_byte;
	sz match_len = m.match_len;
	@pool() {
		String target_path = m.full_path.tcopy();
		if (!self.open_file(cx, target_path)) return;
	};
	Tab* tab = self.active_tab();
	if (!tab) return;
	tab.editor.@change(cx ; kit::Editor* ed) {
		rope::Rope* r = &ed.buffer.text;
		sz lines = r.line_count();
		if (!lines) return;
		sz clamped_line = math::clamp(target_line, (sz)0, lines - 1);
		sz line_start = r.line_start(clamped_line);
		sz line_end = clamped_line + 1 < lines ? r.line_start(clamped_line + 1) - 1 : r.len();
		sz start = math::clamp(line_start + col_byte, line_start, line_end);
		sz end = math::clamp(start + match_len, start, line_end);
		ed.select(start, end);
	};
	cx.focus(tab.editor);
}

<* Apply a completed background `ProjectSearchResult` onto `self` (taking ownership and freeing `res`). *>
fn void apply_project_search_result(Workspace* self, ProjectSearchResult* res) @private {
	defer free_project_search_result(res);
	if (!res || res.gen != self.search.gen) return;
	free_search_matches(&self.search.matches, mem);
	foreach (&m : res.matches) {
		self.search.matches.push(
			{
				.full_path = m.full_path.copy(mem),
				.rel_path = m.rel_path.copy(mem),
				.line = m.line,
				.col_byte = m.col_byte,
				.match_len = m.match_len,
				.preview = m.preview.copy(mem),
				.preview_match_start = m.preview_match_start,
				.preview_match_end = m.preview_match_end,
			}
		);
	}
	self.search.files_with_matches = res.files_with_matches;
	self.search.truncated = res.truncated;
	self.search.searching = false;
	self.search.scroll = { };
}

fn WorkspaceMsg project_search_task(ProjectSearchJob job) @private {
	LibcAllocator libc_alloc;
	defer {
		if (job.root_dir.ptr) job.root_dir.free(&libc_alloc);
		if (job.query.ptr) job.query.free(&libc_alloc);
		if (job.path_filter.ptr) job.path_filter.free(&libc_alloc);
	}
	ProjectSearchResult* res = alloc::new(&libc_alloc, ProjectSearchResult);
	*res = { .gen = job.gen };
	res.matches.init(&libc_alloc);
	@pool() {
		search_workspace_files(
			&libc_alloc,
			job.root_dir,
			job.query,
			job.case_sensitive,
			job.whole_word,
			&res.matches,
			&res.files_with_matches,
			&res.truncated,
			path_filter: job.path_filter
		);
	};
	return { .kind = PROJECT_SEARCH_DONE, .search_result = res };
}

fn void render_search_panel(Workspace* self, Cx* cx, Theme* t) @private {
	cx.@div({ .flex = COLUMN, .grow = 1, .bg = t.background, .clip = true }) {
		Style header = {
			.flex = ROW,
			.wrap = true,
			.align = CENTER,
			.gap = t.space * 1.5f,
			.px = t.space * 2,
			.py = t.space * 1.5f,
			.bg = t.surface,
		};
		cx.@div(
			header,
			cx.on_key("enter", &Workspace.run_project_search),
			cx.on_key("escape", &Workspace.focus_active_editor)
		) {
			render_inline_icon_btn(
				cx,
				t,
				qbui::icon(self.search.replace_open ? Lucide.CHEVRON_DOWN : Lucide.CHEVRON_RIGHT),
				"Toggle Replace in Files",
				cx.on_click(&Workspace.toggle_search_replace_row)
			);
			cx.icon(Lucide.SEARCH, { .w = 13, .color = t.muted });
			cx.view(self.search.input);
			render_search_flag_btn(
				cx,
				t,
				"Aa",
				"Match Case",
				self.search.case_sensitive,
				cx.on_click(&Workspace.toggle_search_case)
			);
			render_search_flag_btn(
				cx,
				t,
				"Ab",
				"Match Whole Word",
				self.search.whole_word,
				cx.on_click(&Workspace.toggle_search_whole_word)
			);
			kit::button(cx, "Search", cx.on_click(&Workspace.run_project_search), GHOST);
			cx.view(self.search.filter_input);
			if (self.search.searching) {
				cx.text("Searching…", { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
			} else if (self.search.last_query.len) {
				String summary = self.search.matches.len() ? string::tformat(
					"%d%s results in %d files",
					self.search.matches.len(),
					self.search.truncated ? "+" : "",
					self.search.files_with_matches
				)
					: "No results";
				cx.text(summary, { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
			}
		};
		if (self.search.replace_open) {
			cx.@div(
				{
					.flex = ROW,
					.wrap = true,
					.align = CENTER,
					.gap = t.space * 1.5f,
					.px = t.space * 2,
					.pb = t.space * 1.5f,
					.bg = t.surface,
				},
				cx.on_key("escape", &Workspace.focus_active_editor)
			) {
				cx.icon(Lucide.PENCIL, { .w = 13, .color = t.muted });
				cx.view(self.search.replace_input);
				kit::button(cx, "Replace All", cx.on_click(&Workspace.replace_in_project), GHOST);
			};
		}
		cx.box({ .h = 1, .bg = t.border });
		// shortcut: qbui gap Cx.@div does not defer self.close(), remove when qbui has it
		// Never `return` early inside `cx.@div`; keep branches inside if/else so `cx.close()` always runs.
		if (!self.root_dir.len) {
			cx.text(
				"Open a folder to search across files.",
				{ .px = t.space * 3, .py = t.space * 2, .color = t.muted, .font_size = t.font_size.sm }
			);
		} else if (!self.search.matches.len()) {
			String empty = self.search.searching ? "Searching…"
				: (self.search.last_query.len ? "No matches found." : "Type a query and press Enter to search.");
			cx.text(empty, { .px = t.space * 3, .py = t.space * 2, .color = t.muted, .font_size = t.font_size.sm });
		} else {
			Style list_style = {
				.flex = COLUMN,
				.grow = 1,
				.bg = t.background,
				.scroll = &self.search.scroll,
				.scroll_bar = { .width = 5, .color = t.muted.alpha(72), .mode = AUTO_HIDE },
			};
			cx.@uniform_list(&self.search.scroll, self.search.matches.len(), SEARCH_ROW_HEIGHT, list_style ; sz idx) {
				SearchMatch* m = &self.search.matches[idx];
				Style row_style = {
					.flex = ROW,
					.align = CENTER,
					.h = SEARCH_ROW_HEIGHT,
					.gap = t.space * 2,
					.px = t.space * 3,
					.hover = { .bg = t.hover },
					.cursor = POINTER,
				};
				cx.@div(row_style, cx.on_click(&Workspace.open_search_match, (usz)idx)) {
					cx.icon(kit::file_icon(m.rel_path), { .w = 12, .color = t.muted });
					cx.textf(
						"%s:%d",
						m.rel_path,
						m.line + 1,
						style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
					);
					TextRun[1] hl = {
						{
							.start = m.preview_match_start,
							.end = m.preview_match_end,
							.color = t.text,
							.background = t.warning.alpha(72),
						}
					};
					if (m.preview_match_end > m.preview_match_start && m.preview_match_end <= m.preview.len) {
						cx.styled_text(
							m.preview,
							hl[..],
							{
								.font = self.font,
								.color = t.text,
								.font_size = t.font_size.sm,
								.ellipsis = true,
								.grow = 1,
							}
						);
					} else {
						cx.text(
							m.preview,
							{
								.font = self.font,
								.color = t.text,
								.font_size = t.font_size.sm,
								.ellipsis = true,
								.grow = 1,
							}
						);
					}
				};
			};
		}
	};
}

fn void render_search_flag_btn(Cx* cx, Theme* t, String label, String tip, bool active, On on) @private {
	Style style = {
		.px = t.space * 1.5f,
		.h = 22,
		.align = CENTER,
		.justify = CENTER,
		.rounded = t.radius.sm,
		.bg = active ? t.selection : { },
		.border = 1,
		.border_color = active ? t.primary : t.border,
		.hover = { .bg = active ? t.selection : t.hover },
		.cursor = POINTER,
	};
	kit::@tooltip(cx, tip) {
		headless::@button(cx, style, on) {
			cx.text(label, { .color = active ? t.text : t.muted, .font_size = t.font_size.sm, .nowrap = true });
		};
	};
}

fn void collect_workspace_files_in(Allocator allocator, String root_dir, List{WorkspaceFile}* out) @private {
	@pool() {
		path::Path? root = path::tnew(root_dir);
		if (catch root) return;
		walk_workspace_dir_in(allocator, root, "", out);
	};
	if (out.len() > 1) quicksort(out.array_view(), &compare_workspace_files);
}

fn void walk_workspace_dir_in(
	Allocator allocator,
	path::Path dir,
	String rel_prefix,
	List{WorkspaceFile}* out
) @private {
	if (out.len() >= MAX_WORKSPACE_FILES) return;
	@pool() {
		path::PathList? entries = path::ls(tmem, dir, no_symlinks: true, relative: true);
		if (catch entries) return;
		foreach (entry : entries) {
			if (out.len() >= MAX_WORKSPACE_FILES) break;
			String name = entry;
			if (!name.len || is_skipped_workspace_entry(name)) continue;
			path::Path? full = dir.tappend(name);
			if (catch full) continue;
			String rel = rel_prefix.len ? string::tformat("%s/%s", rel_prefix, name) : name;
			if (path::is_dir(full)) {
				walk_workspace_dir_in(allocator, full, rel, out);
			} else {
				out.push({ .full_path = ((String)full).copy(allocator), .rel_path = rel.copy(allocator) });
			}
		}
	};
}

fn void scan_file_matches(
	Allocator allocator,
	String full_path,
	String rel_path,
	String content,
	String query,
	bool case_sensitive,
	bool whole_word,
	List{SearchMatch}* out,
	bool* truncated
) @private {
	sz pos = 0;
	sz line_idx = 0;
	while (pos <= content.len) {
		sz nl = pos;
		while (nl < content.len && content[nl] != '\n') nl++;
		String line = content[pos:nl - pos].trim_right("\r");
		if (line.len >= query.len) {
			sz limit = line.len - query.len;
			sz i = 0;
			while (i <= limit) {
				if (match_at(line, query, i, case_sensitive, whole_word)) {
					if (out.len() >= MAX_SEARCH_RESULTS) {
						*truncated = true;
						return;
					}
					SearchMatch m = build_search_match(allocator, full_path, rel_path, line_idx, line, i, query.len);
					out.push(m);
					i += query.len;
				} else {
					i++;
				}
			}
		}
		if (nl >= content.len) break;
		pos = nl + 1;
		line_idx++;
	}
}

fn SearchMatch build_search_match(
	Allocator allocator,
	String full_path,
	String rel_path,
	sz line_idx,
	String line,
	sz col_byte,
	sz match_len
) @private {
	sz lead = 0;
	while (lead < col_byte && (line[lead] == ' ' || line[lead] == '\t')) lead++;
	String trimmed = line[lead..];
	sz rel_start = col_byte - lead;
	sz win_start = 0;
	if (trimmed.len > MAX_SEARCH_PREVIEW_LEN && rel_start > 48) {
		win_start = rel_start - 32;
		while (win_start > 0 && (trimmed[win_start] & 0xC0) == 0x80) win_start--;
	}
	sz win_end = math::min(trimmed.len, win_start + MAX_SEARCH_PREVIEW_LEN);
	while (win_end > win_start && win_end < trimmed.len && (trimmed[win_end] & 0xC0) == 0x80) win_end--;
	String preview = trimmed[win_start:win_end - win_start];
	sz hl_start = math::clamp(rel_start - win_start, (sz)0, preview.len);
	sz hl_end = math::clamp(hl_start + match_len, hl_start, preview.len);
	return {
		.full_path = full_path.copy(allocator),
		.rel_path = rel_path.copy(allocator),
		.line = line_idx,
		.col_byte = col_byte,
		.match_len = match_len,
		.preview = preview.copy(allocator),
		.preview_match_start = hl_start,
		.preview_match_end = hl_end,
	};
}
