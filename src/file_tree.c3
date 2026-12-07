// Collapsible workspace file tree: lazy directory expansion, dirs-first sorting, and virtualized row rendering.
module qbed;
import qbed::logging, qbui, qbui::kit, qbui::entity, std::collections::list, std::io::path, std::math, std::sort;

<* Height of one row in the file tree, in logical pixels. *>
const float FILE_TREE_ROW_HEIGHT = 24;

<* Horizontal indentation per nesting level in the file tree, in logical pixels. *>
const float FILE_TREE_INDENT = 14;

<* One visible row in the flattened workspace file tree. *>
struct TreeRow {
	String path; // heap path on disk
	String name; // heap display name (basename)
	int depth; // nesting level under the workspace root (0 for direct children)
	bool is_dir;
	bool expanded; // true when a directory's immediate children are spliced in below it
}

<*
 Workspace file tree view: reads directories lazily as folders expand, highlights the active file, and notifies its
 `changed` listener (`kit::on_change`) when the user clicks a file row.
*>
struct FileTree {
	String root; // heap path of the open folder; empty when no folder is open
	List{TreeRow} rows; // visible rows in depth-first order
	String active_path; // heap path of the active editor tab, highlighted in the tree
	String selected_path; // heap path of the file last clicked by the user
	Scroll scroll;
	Kept changed; // sent when a file row is clicked; read `selected_path` in the handler
}

<* Create a file tree rooted at `root` (empty for no open folder). Free with the entity or `free`. *>
fn FileTree file_tree(String root = "") {
	FileTree ft;
	ft.rows.init(mem);
	if (root.len) (void)ft.load(root);
	return ft;
}

<* Free all owned strings, rows and listeners of the file tree. *>
fn void FileTree.free(&self) {
	free_rows(&self.rows);
	self.rows.free();
	if (self.root.ptr) self.root.free(mem);
	if (self.active_path.ptr) self.active_path.free(mem);
	if (self.selected_path.ptr) self.selected_path.free(mem);
	self.changed.free();
}

<* Load the top-level entries of `root`, replacing any previous tree; false when `root` cannot be read. *>
fn bool FileTree.load(&self, String root) {
	free_rows(&self.rows);
	replace_string(&self.root, root);
	self.scroll = { };
	if (!root.len) return true;
	return read_dir_rows(root, 0, &self.rows);
}

<* Highlight `path` as the active file in the tree (empty clears the highlight). *>
fn void FileTree.set_active(&self, String path) => replace_string(&self.active_path, path);

<* Expand or collapse the directory at `index`; false when `index` is out of range or not a directory. *>
fn bool FileTree.toggle(&self, sz index) {
	if (index < 0 || index >= self.rows.len()) return false;
	TreeRow* row = &self.rows[index];
	if (!row.is_dir) return false;
	if (row.expanded) {
		collapse_row(self, index);
		return true;
	}
	return expand_row(self, index);
}

<* Handle a click on row `index`: toggle folders in place, or select files and notify listeners. *>
fn void FileTree.click_row(&self, Cx* cx, usz index) {
	if (index >= (usz)self.rows.len()) return cx.skip_render();
	TreeRow* row = &self.rows[(sz)index];
	if (row.is_dir) {
		(void)self.toggle((sz)index);
		return;
	}
	replace_string(&self.selected_path, row.path);
	replace_string(&self.active_path, row.path);
	cx.send(self.changed);
}

<* Render the file tree as a virtualized scrolling list inside the sidebar. *>
fn void FileTree.render(&self, Cx* cx) {
	Theme* t = cx.theme();
	if (!self.root.len) {
		cx.@div({ .flex = COLUMN, .grow = 1, .p = t.space * 3, .gap = t.space }) {
			cx.text("No folder open", { .color = t.muted, .font_size = t.font_size.sm });
		};
		return;
	}
	if (!self.rows.len()) {
		cx.@div({ .flex = COLUMN, .grow = 1, .p = t.space * 3 }) {
			cx.text("Empty folder", { .color = t.muted, .font_size = t.font_size.sm });
		};
		return;
	}
	Style list_style = {
		.grow = 1,
		.py = t.space,
		.scroll_bar = { .width = 6, .color = t.muted.alpha(72) },
	};
	cx.@uniform_list(&self.scroll, self.rows.len(), FILE_TREE_ROW_HEIGHT, list_style ; sz idx) {
		TreeRow* entry = &self.rows[idx];
		bool active = !entry.is_dir && self.active_path.len && entry.path == self.active_path;
		Style row_style = {
			.flex = ROW,
			.align = CENTER,
			.h = FILE_TREE_ROW_HEIGHT,
			.pl = t.space * 2 + (float)entry.depth * FILE_TREE_INDENT,
			.pr = t.space * 2,
			.gap = t.space * 1.5f,
			.bg = active ? t.selection : { },
			.hover = { .bg = active ? t.selection : t.hover },
			.cursor = POINTER,
		};
		cx.@div(row_style, cx.on_click(&FileTree.click_row, (usz)idx)) {
			if (entry.is_dir) {
				cx.icon(entry.expanded ? IconName.CHEVRON_DOWN : IconName.CHEVRON_RIGHT, { .w = 12, .color = t.muted });
				cx.icon(
					entry.expanded ? WorkspaceIcon.FOLDER_OPEN : WorkspaceIcon.FOLDER,
					{ .w = 14, .color = t.muted }
				);
			} else {
				cx.box({ .w = 12 });
				cx.icon(WorkspaceIcon.FILE, { .w = 13, .color = active ? t.primary : t.muted });
			}
			cx.text(entry.name, { .color = t.text, .font_size = 12, .ellipsis = true, .grow = 1 });
		};
	};
}

fn bool is_ignored_entry(String name) @private => name == ".git" || name == ".DS_Store";

fn int compare_tree_rows(TreeRow a, TreeRow b) @private {
	if (a.is_dir != b.is_dir) return a.is_dir ? -1 : 1;
	int cmp = a.name.compare_to_ignore_case(b.name);
	return cmp != 0 ? cmp : a.name.compare_to(b.name);
}

fn bool read_dir_rows(String dir_path, int depth, List{TreeRow}* out) @private {
	@pool() {
		path::Path? dir = path::tnew(dir_path);
		if (catch err = dir) {
			logging::error("invalid directory path %s: %s", dir_path, err);
			return false;
		}
		path::PathList? entries = path::ls(tmem, dir, relative: true);
		if (catch err = entries) {
			logging::error("cannot list %s: %s", dir_path, err);
			return false;
		}
		sz start = out.len();
		foreach (entry : entries) {
			String name = entry;
			if (!name.len || is_ignored_entry(name)) continue;
			path::Path? full = dir.tappend(name);
			if (catch full) continue;
			out.push(
				{
					.path = ((String)full).copy(mem),
					.name = name.copy(mem),
					.depth = depth,
					.is_dir = path::is_dir(full),
				}
			);
		}
		if (out.len() > start + 1) {
			quicksort(out.array_view()[start..], &compare_tree_rows);
		}
	};
	return true;
}

fn bool expand_row(FileTree* self, sz index) @private {
	List{TreeRow} children;
	children.init(mem);
	defer children.free();

	TreeRow* parent = &self.rows[index];
	if (!read_dir_rows(parent.path, parent.depth + 1, &children)) {
		free_rows(&children);
		return false;
	}
	parent.expanded = true;
	sz count = children.len();
	if (!count) return true;

	sz old_len = self.rows.len();
	for (sz i = 0; i < count; i++) self.rows.push({ });
	for (sz i = old_len - 1; i > index; i--) self.rows[i + count] = self.rows[i];
	for (sz i = 0; i < count; i++) self.rows[index + 1 + i] = children[i];
	return true;
}

fn void collapse_row(FileTree* self, sz index) @private {
	int parent_depth = self.rows[index].depth;
	self.rows[index].expanded = false;
	sz end = index + 1;
	while (end < self.rows.len() && self.rows[end].depth > parent_depth) {
		free_tree_row(&self.rows[end]);
		end++;
	}
	sz removed = end - (index + 1);
	if (!removed) return;

	sz remaining = self.rows.len() - end;
	for (sz i = 0; i < remaining; i++) self.rows[index + 1 + i] = self.rows[end + i];
	for (sz i = 0; i < removed; i++) (void)self.rows.pop();
	if (self.scroll.view_h > 0) {
		float max_y = math::max(0f, (float)self.rows.len() * FILE_TREE_ROW_HEIGHT - self.scroll.view_h);
		if (self.scroll.y > max_y) self.scroll.y = max_y;
	}
}

fn void free_tree_row(TreeRow* row) @private {
	if (row.path.ptr) row.path.free(mem);
	if (row.name.ptr) row.name.free(mem);
	*row = { };
}

fn void free_rows(List{TreeRow}* rows) @private {
	foreach (&row : *rows) free_tree_row(row);
	rows.clear();
}

fn void replace_string(String* dst, String src) @private {
	if (dst.ptr == src.ptr && dst.len == src.len) return;
	String copy = src.len ? src.copy(mem) : (String) { };
	if (dst.ptr) dst.free(mem);
	*dst = copy;
}
