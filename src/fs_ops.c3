// Workspace file watching, external disk reload/conflict handling, and file tree operations (create, rename, delete, refresh).
module qbed;
import qbed::logging, qbed::syntax, qbui, qbui::entity, qbui::kit, qbui::kit::headless, std::collections::list, std::io::file, std::io::path, std::math;

<* Active inline file-operation prompt shown at the top of the Files panel. *>
enum FsPromptMode {
	NONE,
	NEW_FILE,
	NEW_FOLDER,
	RENAME_FILE,
	CONFIRM_DELETE,
}

<* State for workspace file-tree operations and inline create/rename/delete prompts. *>
struct WorkspaceFsState {
	entity::Handle{kit::TextField} input;
	FsPromptMode mode;
	String target_path; // heap path targeted by RENAME_FILE or CONFIRM_DELETE
	String menu_target; // heap path last right-clicked in the FileTree context menu
}

<* Free heap memory owned by `self`. *>
fn void WorkspaceFsState.free(&self) {
	if (self.target_path.ptr) self.target_path.free(mem);
	if (self.menu_target.ptr) self.menu_target.free(mem);
	*self = { };
}

<* React to filesystem events under `self.root_dir`: reconcile open tabs and refresh the file tree. *>
fn void Workspace.workspace_fs_changed(&self, Cx* cx, FileChange change) {
	if (is_ignored_workspace_path(
		change.path
	) && (!change.old_path.len || is_ignored_workspace_path(change.old_path))) {
		return cx.skip_render();
	}
	bool touched = false;
	@pool() {
		String key1 = change.path.len ? canonical_file_key(tmem, change.path) : "";
		String key2 = change.old_path.len ? canonical_file_key(tmem, change.old_path) : "";
		foreach (i, &tab : self.tabs) {
			if (!tab.path.len) continue;
			String tk = canonical_file_key(tmem, tab.path);
			if ((key1.len && tk == key1) || (key2.len && tk == key2)) {
				if (reconcile_tab_with_disk(self, cx, (sz)i)) touched = true;
			}
		}
	};
	if (self.root_dir.len && (!change.path.len || !is_ignored_workspace_path(change.path))) {
		refresh_file_tree(self, cx);
		touched = true;
	}
	if (!touched) cx.skip_render();
}

<* Reload the tab identified by `tab_id` from disk, discarding unsaved edits and preserving caret position. *>
fn void Workspace.reload_tab_from_disk(&self, Cx* cx, ulong tab_id) {
	sz idx = find_tab_by_id(self, tab_id);
	if (idx < 0) return;
	(void)reload_tab_at(self, cx, idx, quiet: false);
}

<* Reload the active tab from disk. *>
fn void Workspace.reload_active_file(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	(void)reload_tab_at(self, cx, self.active, quiet: false);
}

<* Refresh the workspace file tree on disk while preserving expanded folders and scroll offset. *>
fn void Workspace.refresh_files(&self, Cx* cx) {
	if (self.pending != NONE || !self.root_dir.len) return;
	refresh_file_tree(self, cx);
	self.set_status("Refreshed files");
}

<* Open an inline prompt in the Files panel to create a file or folder, rename, or confirm deleting the active file. *>
fn void Workspace.start_fs_prompt(&self, Cx* cx, FsPromptMode mode) {
	self.start_fs_prompt_for(cx, mode, self.active_path());
}

<* Open an inline prompt in the Files panel targeting `target` (a file or directory path). *>
fn void Workspace.start_fs_prompt_for(&self, Cx* cx, FsPromptMode mode, String target) {
	if (self.pending != NONE) return;
	if ((mode == NEW_FILE || mode == NEW_FOLDER) && !self.root_dir.len) {
		self.set_status("Open a folder first", is_error: true);
		return;
	}
	if (mode == RENAME_FILE || mode == CONFIRM_DELETE) {
		if (!target.len) {
			self.set_status("No saved file selected", is_error: true);
			return;
		}
		replace_string(&self.fs.target_path, target);
	} else {
		replace_string(&self.fs.target_path, "");
	}

	self.dock.@change(cx ; kit::Dock* d) {
		dock_show_panel(d, PANEL_FILES);
	};
	self.fs.mode = mode;
	if (mode == CONFIRM_DELETE) return;

	@pool() {
		String seed = "";
		if (mode == RENAME_FILE) {
			seed = self.root_dir.len ? display_path(self.fs.target_path, self.root_dir)
				: file_name(self.fs.target_path);
		} else if (target.len && self.root_dir.len) {
			String rel = display_path(target, self.root_dir);
			if (file::is_dir(target)) {
				if (rel.len && rel != target) seed = string::tformat("%s/", rel);
			} else {
				String parent = directory_of(rel);
				if (parent.len && rel != target) seed = string::tformat("%s/", parent);
			}
		}
		self.fs.input.@change(cx ; kit::TextField* tf) {
			tf.set_text(seed);
			if (mode == RENAME_FILE) {
				tf.act(cx, kit::TextAction.SELECT_ALL);
			} else {
				tf.act(cx, kit::TextAction.END);
			}
		};
	};
	cx.focus(self.fs.input);
}

<* Cancel any open inline file-operation prompt and restore editor focus. *>
fn void Workspace.cancel_fs_prompt(&self, Cx* cx) {
	if (self.fs.mode == NONE) return;
	self.fs.mode = NONE;
	replace_string(&self.fs.target_path, "");
	restore_editor_focus(self, cx);
}

<* Execute the current inline create or rename file prompt from `self.fs.input`. *>
fn void Workspace.submit_fs_prompt(&self, Cx* cx) {
	if (self.fs.mode == NONE || self.fs.mode == CONFIRM_DELETE) return;
	FsPromptMode mode = self.fs.mode;
	@pool() {
		String raw = self.fs.input.get(cx)!!.text().trim();
		if (!raw.len) {
			self.set_status("Enter a path", is_error: true);
			return;
		}
		String dest = resolve_workspace_rel_path(tmem, self, raw, mode == RENAME_FILE ? self.fs.target_path : "");
		if (!dest.len) {
			self.set_status("Invalid path", is_error: true);
			return;
		}
		switch (mode) {
			case NEW_FILE:
				if (!create_workspace_file(self, cx, dest)) return;
			case NEW_FOLDER:
				if (!create_workspace_folder(self, cx, dest)) return;
			case RENAME_FILE:
				String src = self.fs.target_path.tcopy();
				if (!rename_workspace_file(self, cx, src, dest)) return;
			default: break;
		}
	};
	self.fs.mode = NONE;
	replace_string(&self.fs.target_path, "");
}

<* Delete the file currently queued in `self.fs.target_path` and close its tab if open. *>
fn void Workspace.confirm_delete_file(&self, Cx* cx) {
	if (self.fs.mode != CONFIRM_DELETE || !self.fs.target_path.len) return;
	@pool() {
		String target = self.fs.target_path.tcopy();
		if (catch err = file::delete(target)) {
			logging::error("cannot delete %s: %s", target, err);
			self.set_status(string::tformat("Cannot delete %s: %s", file_name(target), err), is_error: true);
			self.toaster.show(
				cx,
				{
					.title = "Cannot delete file",
					.description = string::tformat("%s: %s", file_name(target), err),
					.kind = ERROR,
				}
			);
			return;
		}
		sz open_idx = find_tab_by_canonical_path(self, target);
		if (open_idx >= 0) remove_tab(self, cx, open_idx);
		refresh_file_tree(self, cx);
		self.set_status(string::tformat("Deleted %s", file_name(target)));
		self.append_output(string::tformat("deleted %s", target));
	};
	self.fs.mode = NONE;
	replace_string(&self.fs.target_path, "");
}

<* Create a new file on disk at `dest` (making parent folders as needed), refresh the tree, and open it. *>
fn bool create_workspace_file(Workspace* self, Cx* cx, String dest) @private {
	if (file::exists(dest)) {
		self.set_status(string::tformat("%s already exists", file_name(dest)), is_error: true);
		return false;
	}
	String parent = directory_of(dest);
	if (parent.len) {
		if (try dir = path::tnew(parent)) (void)path::mkdir(dir, recursive: true);
	}
	if (catch err = file::save(dest, "")) {
		logging::error("cannot create %s: %s", dest, err);
		self.set_status(string::tformat("Cannot create %s: %s", file_name(dest), err), is_error: true);
		return false;
	}
	refresh_file_tree(self, cx);
	(void)self.open_file(cx, dest);
	self.set_status(string::tformat("Created %s", file_name(dest)));
	self.append_output(string::tformat("created %s", dest));
	return true;
}

<* Create a new folder on disk at `dest` and refresh the workspace file tree. *>
fn bool create_workspace_folder(Workspace* self, Cx* cx, String dest) @private {
	if (file::exists(dest)) {
		self.set_status(string::tformat("%s already exists", file_name(dest)), is_error: true);
		return false;
	}
	path::Path? dir = path::tnew(dest);
	if (catch err = dir) {
		self.set_status("Invalid folder path", is_error: true);
		return false;
	}
	if (catch err = path::mkdir(dir, recursive: true)) {
		logging::error("cannot create folder %s: %s", dest, err);
		self.set_status(string::tformat("Cannot create %s: %s", file_name(dest), err), is_error: true);
		return false;
	}
	refresh_file_tree(self, cx);
	self.set_status(string::tformat("Created folder %s", file_name(dest)));
	self.append_output(string::tformat("created folder %s", dest));
	return true;
}

<* Move file `src` to `dest` on disk (cross-platform via std::io::file) and update any open tab. *>
fn bool rename_workspace_file(Workspace* self, Cx* cx, String src, String dest) @private {
	if (canonical_file_key(tmem, src) == canonical_file_key(tmem, dest)) return true;
	if (file::exists(dest)) {
		self.set_status(string::tformat("%s already exists", file_name(dest)), is_error: true);
		return false;
	}
	char[]? data = file::load_temp(src);
	if (catch err = data) {
		self.set_status(string::tformat("Cannot read %s: %s", file_name(src), err), is_error: true);
		return false;
	}
	String parent = directory_of(dest);
	if (parent.len) {
		if (try dir = path::tnew(parent)) (void)path::mkdir(dir, recursive: true);
	}
	if (catch err = file::save(dest, data)) {
		self.set_status(string::tformat("Cannot write %s: %s", file_name(dest), err), is_error: true);
		return false;
	}
	if (catch err = file::delete(src)) {
		logging::warn("renamed %s to %s but could not remove original: %s", src, dest, err);
	}

	sz open_idx = find_tab_by_canonical_path(self, src);
	if (open_idx >= 0) {
		Tab* tab = &self.tabs[open_idx];
		lsp_tab_closed(self, cx, tab);
		replace_string(&tab.path, normalized_path(dest));
		tab.disk_stamp = probe_file_stamp(tab.path);
		tab.disk_conflict = false;
		tab.syntax.tree.set_language(syntax::language_for_path(tab.path));
		if (tab.dock_panel >= 0) {
			self.dock.@change(cx ; kit::Dock* d) {
				String name = file_name(tab.path);
				String detail = tab_parent_hint(self, open_idx);
				String new_id = tab_dock_id(tab, tmem);
				int clash = d.find(new_id);
				if (clash >= 0 && clash != tab.dock_panel) new_id = string::tformat("%s#%d", tab.path, tab.id);
				d.rename(tab.dock_panel, name, detail, id: new_id);
				d.panels[tab.dock_panel].icon = kit::file_icon(name);
			};
		}
		lsp_tab_opened(self, cx, tab);
		tab.editor.notify(cx);
	}
	refresh_file_tree(self, cx);
	sync_tree_active(self, cx);
	self.set_status(string::tformat("Renamed to %s", file_name(dest)));
	self.append_output(string::tformat("renamed %s -> %s", src, dest));
	return true;
}

<* Reconcile open tab `idx` against its file on disk, reloading when clean or warning on conflict. *>
fn bool reconcile_tab_with_disk(Workspace* self, Cx* cx, sz idx) @private {
	if (idx < 0 || idx >= self.tabs.len()) return false;
	Tab* tab = &self.tabs[idx];
	if (!tab.path.len) return false;
	FileStamp current = probe_file_stamp(tab.path);
	if (stamps_equal(current, tab.disk_stamp)) return false;

	if (!current.exists) {
		tab.disk_stamp = { };
		tab.disk_conflict = true;
		@pool() {
			String name = file_name(tab.path);
			self.set_status(string::tformat("%s was deleted on disk", name), is_error: true);
			self.toaster.show(
				cx,
				{
					.title = "File deleted on disk",
					.description = display_path(tab.path, self.root_dir),
					.kind = WARNING,
				}
			);
		};
		return true;
	}

	kit::Editor* ed = tab.editor.get(cx)!!;
	if (!ed.modified()) {
		return reload_tab_at(self, cx, idx, quiet: true);
	}

	tab.disk_stamp = current;
	tab.disk_conflict = true;
	@pool() {
		String name = file_name(tab.path);
		self.set_status(string::tformat("%s changed on disk (unsaved edits kept)", name), is_error: true);
		self.toaster.show(
			cx,
			{
				.title = "File changed on disk",
				.description = display_path(tab.path, self.root_dir),
				.kind = WARNING,
				.duration = kit::TOAST_FOREVER,
				.action = "Reload",
				.on_action = cx.handler(&Workspace.reload_tab_from_disk, tab.id),
			}
		);
	};
	return true;
}

fn bool reload_tab_at(Workspace* self, Cx* cx, sz idx, bool quiet) @private {
	if (idx < 0 || idx >= self.tabs.len()) return false;
	Tab* tab = &self.tabs[idx];
	if (!tab.path.len) return false;
	@pool() {
		char[]? data = file::load_temp(tab.path);
		if (catch err = data) {
			self.set_status(string::tformat("Cannot reload %s: %s", file_name(tab.path), err), is_error: true);
			return false;
		}
		if (is_binary_data(data)) {
			self.set_status(string::tformat("Cannot reload binary file %s", file_name(tab.path)), is_error: true);
			return false;
		}
		tab.editor.@change(cx ; kit::Editor* ed) {
			sz old_caret = ed.caret();
			ed.set_text((String)data);
			sz clamped = math::min(old_caret, ed.buffer.text.len());
			ed.select(clamped, clamped, reveal: false);
		};
		tab.disk_stamp = probe_file_stamp(tab.path);
		tab.disk_conflict = false;
		lsp_on_editor_changed(self, cx, tab);
		String msg = string::tformat("Reloaded %s", file_name(tab.path));
		self.set_status(msg);
		self.append_output(string::tformat("reloaded %s", tab.path));
		if (!quiet) {
			self.toaster.show(
				cx,
				{
					.title = "Reloaded from disk",
					.description = display_path(tab.path, self.root_dir),
					.kind = INFO,
					.duration = qbui::ms(2000),
				}
			);
		}
	};
	return true;
}

fn void refresh_file_tree(Workspace* self, Cx* cx) @private {
	if (!self.root_dir.len) return;
	self.tree.@change(cx ; kit::FileTree* ft) {
		(void)ft.refresh();
	};
}

<* Filter callback for `kit::FileTree.ignore_of`: skips VCS and build directories consistently with Quick Open. *>
fn bool workspace_file_tree_ignore(void* data, kit::FileTreeRow* row) @private => is_skipped_workspace_entry(row.name);

<* Decoration callback for `kit::FileTree.decor_of`: marks files with their Git working-tree color and badge. *>
fn kit::FileDecor workspace_file_tree_decor(void* data, kit::FileTreeRow* row) @private {
	Workspace* w = data;
	if (!w || !row || row.is_dir || !row.path.len || !w.tasks.file_statuses.len()) return { };
	@pool() {
		String key = canonical_file_key(tmem, row.path);
		if (try st = w.tasks.file_statuses.get(key)) {
			Color c;
			switch (st) {
				case MODIFIED: c = w.tasks.git_color_modified;
				case ADDED:
				case UNTRACKED: c = w.tasks.git_color_added;
				case DELETED: c = w.tasks.git_color_deleted;
				case RENAMED: c = w.tasks.git_color_renamed;
				case CLEAN: return { };
			}
			return { .color = c, .badge = st.badge };
		}
	};
	return { };
}

<* Open the context menu for the file-tree row that was right-clicked (`FileTree.on_menu`). *>
fn void Workspace.file_tree_menu(&self, Cx* cx) {
	if (self.pending != NONE) return;
	String target = self.tree.get(cx)!!.menu_path;
	if (!target.len) return;
	replace_string(&self.fs.menu_target, target);
	bool is_dir = file::is_dir(target);
	if (is_dir) {
		cx.show_menu(
			{
				{
					.label = "New File Here…",
					.on = cx.handler(&Workspace.tree_menu_prompt, FsPromptMode.NEW_FILE),
					.icon = qbui::icon(Lucide.FILE_PLUS),
				},
				{
					.label = "New Folder Here…",
					.on = cx.handler(&Workspace.tree_menu_prompt, FsPromptMode.NEW_FOLDER),
					.icon = qbui::icon(Lucide.FOLDER_PLUS),
				},
				{ },
				{
					.label = "Rename…",
					.on = cx.handler(&Workspace.tree_menu_prompt, FsPromptMode.RENAME_FILE),
					.icon = qbui::icon(Lucide.PENCIL),
				},
				{
					.label = "Delete…",
					.on = cx.handler(&Workspace.tree_menu_prompt, FsPromptMode.CONFIRM_DELETE),
					.icon = qbui::icon(Lucide.TRASH_2),
				},
				{ },
				{
					.label = "Copy Relative Path",
					.on = cx.handler(&Workspace.tree_menu_copy_rel_path),
					.icon = qbui::icon(Lucide.COPY),
				},
			}
		);
		return;
	}
	cx.show_menu(
		{
			{
				.label = "Open",
				.on = cx.handler(&Workspace.tree_menu_open),
				.icon = qbui::icon(Lucide.FILE_CODE),
			},
			{
				.label = "New File in Folder…",
				.on = cx.handler(&Workspace.tree_menu_prompt, FsPromptMode.NEW_FILE),
				.icon = qbui::icon(Lucide.FILE_PLUS),
			},
			{ },
			{
				.label = "Rename…",
				.on = cx.handler(&Workspace.tree_menu_prompt, FsPromptMode.RENAME_FILE),
				.icon = qbui::icon(Lucide.PENCIL),
			},
			{
				.label = "Delete…",
				.on = cx.handler(&Workspace.tree_menu_prompt, FsPromptMode.CONFIRM_DELETE),
				.icon = qbui::icon(Lucide.TRASH_2),
			},
			{ },
			{
				.label = "Copy Relative Path",
				.on = cx.handler(&Workspace.tree_menu_copy_rel_path),
				.icon = qbui::icon(Lucide.COPY),
			},
		}
	);
}

fn void Workspace.tree_menu_open(&self, Cx* cx) {
	if (!self.fs.menu_target.len) return;
	@pool() {
		(void)self.open_file(cx, self.fs.menu_target.tcopy());
	};
}

fn void Workspace.tree_menu_prompt(&self, Cx* cx, FsPromptMode mode) {
	@pool() {
		self.start_fs_prompt_for(cx, mode, self.fs.menu_target.tcopy());
	};
}

fn void Workspace.tree_menu_copy_rel_path(&self, Cx* cx) {
	if (!self.fs.menu_target.len) return;
	@pool() {
		copy_tab_relative_path(self, cx, self.fs.menu_target.tcopy());
	};
}

fn void sync_workspace_watch(Workspace* self, Cx* cx) @private {
	if (!self.watch_workspace) return;
	if ((ulong)self.workspace_watch) {
		cx.unwatch(self.workspace_watch);
		self.workspace_watch = (WatchId)0;
	}
	if (self.root_dir.len && file::is_dir(self.root_dir)) {
		self.workspace_watch = cx.watch(self.root_dir, &Workspace.workspace_fs_changed, recursive: true) ?? (WatchId)0;
	}
}

fn sz find_tab_by_canonical_path(Workspace* self, String target) @private {
	if (!target.len) return -1;
	@pool() {
		String key = canonical_file_key(tmem, target);
		foreach (i, &tab : self.tabs) {
			if (tab.path.len && canonical_file_key(tmem, tab.path) == key) return (sz)i;
		}
	};
	return -1;
}

fn bool is_ignored_workspace_path(String p) @private {
	if (!p.len) return false;
	sz pos = 0;
	while (pos < p.len) {
		sz sep = pos;
		while (sep < p.len && p[sep] != '/' && p[sep] != '\\') sep++;
		String seg = p[pos:sep - pos];
		if (seg.len && is_skipped_workspace_entry(seg)) return true;
		pos = sep + 1;
	}
	return false;
}

fn String resolve_workspace_rel_path(Allocator allocator, Workspace* self, String raw, String fallback_file) @private {
	if (raw.contains("..")) return "";
	String base_dir = self.root_dir;
	if (!base_dir.len && fallback_file.len) base_dir = directory_of(fallback_file);
	if (!base_dir.len) return "";
	path::Path? base = path::tnew(base_dir);
	if (catch base) return "";
	path::Path? full = base.tappend(raw);
	if (catch full) return "";
	return ((String)full).copy(allocator);
}

fn void render_files_panel_with_actions(Workspace* self, Cx* cx, Theme* t) @private {
	cx.@div({ .flex = COLUMN, .grow = 1, .bg = t.background }) {
		if (self.root_dir.len) {
			cx.@div(
				{
					.flex = ROW,
					.align = CENTER,
					.justify = SPACE_BETWEEN,
					.px = t.space * 2,
					.py = t.space,
					.bg = t.surface,
				}
			) {
				cx.text(
					file_name(self.root_dir),
					{ .color = t.muted, .font_size = t.font_size.sm, .ellipsis = true, .grow = 1 }
				);
				cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space / 2 }) {
					render_inline_icon_btn(
						cx,
						t,
						qbui::icon(Lucide.FILE_PLUS),
						"New File in Folder",
						cx.on_click(&Workspace.start_fs_prompt, FsPromptMode.NEW_FILE)
					);
					render_inline_icon_btn(
						cx,
						t,
						qbui::icon(Lucide.FOLDER_PLUS),
						"New Folder",
						cx.on_click(&Workspace.start_fs_prompt, FsPromptMode.NEW_FOLDER)
					);
					render_inline_icon_btn(
						cx,
						t,
						qbui::icon(Lucide.PENCIL),
						"Rename Active File",
						cx.on_click(&Workspace.start_fs_prompt, FsPromptMode.RENAME_FILE)
					);
					render_inline_icon_btn(
						cx,
						t,
						qbui::icon(Lucide.TRASH_2),
						"Delete Active File",
						cx.on_click(&Workspace.start_fs_prompt, FsPromptMode.CONFIRM_DELETE)
					);
					render_inline_icon_btn(
						cx,
						t,
						qbui::icon(Lucide.REFRESH_CW),
						"Refresh Files",
						cx.on_click(&Workspace.refresh_files)
					);
				};
			};
			cx.box({ .h = 1, .bg = t.border });
		}
		if (self.fs.mode != NONE) {
			render_fs_prompt_bar(self, cx, t);
			cx.box({ .h = 1, .bg = t.border });
		}
		cx.view(self.tree);
	};
}

fn void render_fs_prompt_bar(Workspace* self, Cx* cx, Theme* t) @private {
	if (self.fs.mode == CONFIRM_DELETE) {
		cx.@div({ .flex = COLUMN, .gap = t.space, .p = t.space * 2, .bg = t.surface }) {
			cx.textf(
				"Delete %s?",
				file_name(self.fs.target_path),
				style: { .color = t.danger, .font_size = t.font_size.sm, .ellipsis = true }
			);
			cx.@div({ .flex = ROW, .gap = t.space }) {
				kit::button(cx, "Delete", cx.on_click(&Workspace.confirm_delete_file), DANGER);
				kit::button(cx, "Cancel", cx.on_click(&Workspace.cancel_fs_prompt), GHOST);
			};
		};
		return;
	}
	String label = self.fs.mode == NEW_FILE ? "New file:" : (self.fs.mode == NEW_FOLDER ? "New folder:" : "Rename to:");
	cx.@div(
		{ .flex = COLUMN, .gap = t.space, .p = t.space * 2, .bg = t.surface },
		cx.on_key("enter", &Workspace.submit_fs_prompt),
		cx.on_key("escape", &Workspace.cancel_fs_prompt)
	) {
		cx.text(label, { .color = t.muted, .font_size = t.font_size.sm });
		cx.view(self.fs.input);
	};
}
