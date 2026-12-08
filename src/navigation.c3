// Document symbol outline picker (Cmd/Ctrl+R), editor breadcrumbs bar, navigation back/forward history, and multi-definition picker.
module qbed;
import qbui::kit::lsp, qbed::syntax, qbui, qbui::entity, qbui::kit, qbui::kit::headless, std::collections::list, std::io::file, std::math;

<* Maximum entries kept in the back/forward navigation stacks. *>
const sz MAX_NAV_HISTORY = 64;

<* Limits for workspace-wide symbol collection (`Cmd/Ctrl+T`). *>
const sz MAX_WORKSPACE_SYMBOL_FILES = 500;
const sz MAX_WORKSPACE_SYMBOLS = 2000;
const long MAX_WORKSPACE_SYMBOL_FILE_BYTES = 512 * 1024;

<* One symbol discovered across the open workspace for the `Cmd/Ctrl+T` picker. *>
struct WorkspaceSymbol {
	String name;
	String full_path;
	String rel_path;
	syntax::SymbolKind kind;
	sz line; // 0-based line number
	sz start_byte;
}

<* Free heap strings inside `list` and clear it. *>
fn void free_workspace_symbols(List{WorkspaceSymbol}* list, Allocator allocator) {
	foreach (&s : *list) {
		if (s.name.ptr) s.name.free(allocator);
		if (s.full_path.ptr) s.full_path.free(allocator);
		if (s.rel_path.ptr) s.rel_path.free(allocator);
	}
	list.clear();
}

<* One recorded cursor location in the workspace navigation history. *>
struct NavLocation {
	String path; // heap-owned file path
	sz offset; // byte offset in the file
}

<* Back and forward navigation history stacks for a workspace. *>
struct NavHistory {
	List{NavLocation} back;
	List{NavLocation} forward;
	bool navigating; // suppresses re-recording while jumping via Back/Forward
}

<* Initialize empty navigation stacks in `self`. *>
fn void NavHistory.init(&self) {
	*self = { };
	self.back.init(mem);
	self.forward.init(mem);
}

<* Free all heap paths and stacks owned by `self`. *>
fn void NavHistory.free(&self) {
	clear_nav_list(&self.back);
	self.back.free();
	clear_nav_list(&self.forward);
	self.forward.free();
	*self = { };
}

<* Record the active editor's current `(path, caret)` on the back stack before jumping elsewhere. *>
fn void record_nav_point(Workspace* self, Cx* cx) @private {
	if (self.nav.navigating) return;
	Tab* tab = self.active_tab();
	if (!tab || !tab.path.len) return;
	kit::Editor* ed = tab.editor.get(cx)!!;
	sz off = ed.caret();
	if (self.nav.back.len()) {
		NavLocation* prev = &self.nav.back[^1];
		if (prev.path == tab.path && math::abs(prev.offset - off) <= 8) return;
	}
	if (self.nav.back.len() >= MAX_NAV_HISTORY) {
		if (self.nav.back[0].path.ptr) self.nav.back[0].path.free(mem);
		self.nav.back.remove_at(0);
	}
	self.nav.back.push({ .path = tab.path.copy(mem), .offset = off });
	clear_nav_list(&self.nav.forward);
}

<* Jump back to the previous recorded navigation location, pushing the current spot onto the forward stack. *>
fn void Workspace.navigate_back(&self, Cx* cx) {
	if (self.pending != NONE || !self.nav.back.len()) return;
	NavLocation target = self.nav.back.pop()!!;
	defer if (target.path.ptr) target.path.free(mem);

	Tab* cur = self.active_tab();
	if (cur && cur.path.len) {
		sz cur_off = cur.editor.get(cx)!!.caret();
		self.nav.forward.push({ .path = cur.path.copy(mem), .offset = cur_off });
	}
	jump_to_nav_location(self, cx, target.path, target.offset);
}

<* Jump forward to the next recorded navigation location, pushing the current spot onto the back stack. *>
fn void Workspace.navigate_forward(&self, Cx* cx) {
	if (self.pending != NONE || !self.nav.forward.len()) return;
	NavLocation target = self.nav.forward.pop()!!;
	defer if (target.path.ptr) target.path.free(mem);

	Tab* cur = self.active_tab();
	if (cur && cur.path.len) {
		sz cur_off = cur.editor.get(cx)!!.caret();
		self.nav.back.push({ .path = cur.path.copy(mem), .offset = cur_off });
	}
	jump_to_nav_location(self, cx, target.path, target.offset);
}

<* Open the CommandPalette in SYMBOLS mode listing all extracted symbols in the active document. *>
fn void Workspace.open_symbol_picker(&self, Cx* cx) {
	if (self.pending != NONE || self.active < 0) return;
	if (self.palette_open(cx) && self.palette_mode == SYMBOLS) {
		close_palette(self, cx);
		restore_editor_focus(self, cx);
		return;
	}
	Tab* tab = self.active_tab();
	if (!tab || !tab.syntax) return;
	kit::Editor* ed = tab.editor.get(cx)!!;
	ensure_tab_symbols(tab, ed);

	syntax::free_document_symbols(&self.palette_symbols, mem);
	foreach (&sym : tab.syntax.symbols) {
		self.palette_symbols.push(
			{
				.name = sym.name.copy(mem),
				.kind = sym.kind,
				.line = sym.line,
				.start_byte = sym.start_byte,
				.end_byte = sym.end_byte,
			}
		);
	}
	@pool() {
		kit::PaletteItem[] items = mem::temp_array(kit::PaletteItem, self.palette_symbols.len());
		foreach (i, &sym : self.palette_symbols) {
			items[i] = {
				.label = sym.name,
				.detail = string::tformat("%s · Ln %d", sym.kind.label, sym.line + 1),
				.icon = symbol_kind_icon(sym.kind),
			};
		}
		self.palette_mode = SYMBOLS;
		self.palette.@change(cx ; kit::CommandPalette* pal) {
			pal.open_items(cx, items, placeholder: "Go to symbol in file…", empty_message: "No symbols in this file");
		};
	};
}

<* Open the CommandPalette in WORKSPACE_SYMBOLS mode listing symbols across all supported files in the workspace. *>
fn void Workspace.open_workspace_symbol_picker(&self, Cx* cx) {
	if (self.pending != NONE) return;
	if (self.palette_open(cx) && self.palette_mode == WORKSPACE_SYMBOLS) {
		close_palette(self, cx);
		restore_editor_focus(self, cx);
		return;
	}
	free_workspace_symbols(&self.palette_workspace_symbols, mem);

	@pool() {
		// Index open tabs first using live in-memory buffer text so unsaved declarations show immediately.
		List{String} indexed_paths;
		indexed_paths.tinit(self.tabs.len());
		foreach (&tab : self.tabs) {
			if (!tab.path.len || !tab.syntax) continue;
			kit::Editor* ed = tab.editor.get(cx)!!;
			ensure_tab_symbols(tab, ed);
			String rel = display_path(tab.path, self.root_dir);
			indexed_paths.push(tab.path);
			foreach (&sym : tab.syntax.symbols) {
				if (self.palette_workspace_symbols.len() >= MAX_WORKSPACE_SYMBOLS) break;
				self.palette_workspace_symbols.push(
					{
						.name = sym.name.copy(mem),
						.full_path = tab.path.copy(mem),
						.rel_path = rel.copy(mem),
						.kind = sym.kind,
						.line = sym.line,
						.start_byte = sym.start_byte,
					}
				);
			}
		}

		if (self.root_dir.len && self.syntax && self.palette_workspace_symbols.len() < MAX_WORKSPACE_SYMBOLS) {
			List{WorkspaceFile} files;
			files.init(mem);
			defer {
				free_workspace_files(&files);
				files.free();
			}
			collect_workspace_files(self.root_dir, &files);

			sz scanned = 0;
			foreach (&wf : files) {
				if (scanned >= MAX_WORKSPACE_SYMBOL_FILES) break;
				if (self.palette_workspace_symbols.len() >= MAX_WORKSPACE_SYMBOLS) break;
				syntax::Language lang = syntax::language_for_path(wf.rel_path);
				if (lang == PLAIN) continue;

				bool already_indexed = false;
				foreach (p : indexed_paths) {
					if (p == wf.full_path) {
						already_indexed = true;
						break;
					}
				}
				if (already_indexed) continue;

				if (try fsize = file::get_size(wf.full_path)) {
					if (fsize <= 0 || fsize > MAX_WORKSPACE_SYMBOL_FILE_BYTES) continue;
				} else {
					continue;
				}
				scanned++;
				@pool() {
					char[]? raw = file::load_temp(wf.full_path);
					if (catch raw) continue;
					String text = (String)raw;
					syntax::SyntaxTree tree;
					tree.init(tmem, lang);
					defer tree.free();
					tree.parse(self.syntax, text);

					List{syntax::DocumentSymbol} syms;
					syms.tinit();
					tree.extract_symbols(text, tmem, &syms);
					foreach (&sym : syms) {
						if (self.palette_workspace_symbols.len() >= MAX_WORKSPACE_SYMBOLS) break;
						self.palette_workspace_symbols.push(
							{
								.name = sym.name.copy(mem),
								.full_path = wf.full_path.copy(mem),
								.rel_path = wf.rel_path.copy(mem),
								.kind = sym.kind,
								.line = sym.line,
								.start_byte = sym.start_byte,
							}
						);
					}
				};
			}
		}

		kit::PaletteItem[] items = mem::temp_array(kit::PaletteItem, self.palette_workspace_symbols.len());
		foreach (i, &sym : self.palette_workspace_symbols) {
			items[i] = {
				.label = sym.name,
				.detail = string::tformat("%s · %s:%d", sym.kind.label, sym.rel_path, sym.line + 1),
				.icon = symbol_kind_icon(sym.kind),
			};
		}
		self.palette_mode = WORKSPACE_SYMBOLS;
		String empty = self.root_dir.len ? "No symbols found in workspace"
			: "Open a folder or source file to search symbols";
		self.palette.@change(cx ; kit::CommandPalette* pal) {
			pal.open_items(cx, items, placeholder: "Go to symbol in workspace…", empty_message: empty);
		};
	};
}

<* Jump to a single LSP definition location, or open the definition picker when multiple locations are returned. *>
fn void Workspace.handle_definition_locations(&self, Cx* cx, lsp::Location[] locations) {
	if (!locations.len) {
		self.set_status("No definition found");
		self.toaster.show(cx, { .title = "No definition found", .kind = INFO, .duration = qbui::ms(2500) });
		return;
	}
	if (locations.len > 1) {
		open_definition_picker(self, cx, locations);
		return;
	}
	lsp::Location* loc = &locations[0];
	@pool() {
		String target_path = lsp::uri_to_path(tmem, loc.uri);
		if (!target_path.len) return;
		record_nav_point(self, cx);
		if (!self.open_file(cx, target_path)) return;
		Tab* active = self.active_tab();
		if (active) jump_tab_to_position(self, cx, active, loc.range.start);
	};
}

<* Open the CommandPalette in DEFINITIONS mode to choose among multiple LSP definition locations. *>
fn void open_definition_picker(Workspace* self, Cx* cx, lsp::Location[] locations) @private {
	clear_palette_definitions(&self.palette_definitions);
	foreach (&loc : locations) {
		self.palette_definitions.push({ .uri = loc.uri.copy(mem), .range = loc.range });
	}
	@pool() {
		kit::PaletteItem[] items = mem::temp_array(kit::PaletteItem, self.palette_definitions.len());
		foreach (i, &loc : self.palette_definitions) {
			String fs_path = lsp::uri_to_path(tmem, loc.uri);
			String label = display_path(fs_path, self.root_dir);
			items[i] = {
				.label = label,
				.detail = string::tformat("Ln %d, Col %d", loc.range.start.line + 1, loc.range.start.character + 1),
				.icon = kit::file_icon(label),
			};
		}
		self.palette_mode = DEFINITIONS;
		self.palette.@change(cx ; kit::CommandPalette* pal) {
			pal.open_items(cx, items, placeholder: "Choose definition…", empty_message: "No definitions");
		};
	};
}

<* Clear heap URIs inside `defs`. *>
fn void clear_palette_definitions(List{lsp::Location}* defs) @private {
	foreach (&loc : *defs) {
		if (loc.uri.ptr) loc.uri.free(mem);
	}
	defs.clear();
}

<* Restart the C3 language server cleanly, clearing any previous startup failure flag. *>
fn void Workspace.restart_lsp(&self, Cx* cx) {
	if (self.pending != NONE) return;
	self.lsp.start_failed = false;
	lsp_restart_for_root(self, cx);
	self.set_status("Restarting ccu-lsp…");
}

<* Refresh `tab.syntax.symbols` if the editor buffer revision or language changed since last extraction. *>
fn void ensure_tab_symbols(Tab* tab, kit::Editor* ed) @private {
	if (!tab || !tab.syntax || !ed) return;
	TabSyntax* st = tab.syntax;
	if (st.symbols_ready && st.symbols_revision == ed.revision && st.symbols_language == st.tree.language) return;
	st.symbols_ready = true;
	st.symbols_revision = ed.revision;
	st.symbols_language = st.tree.language;
	if (st.tree.language == PLAIN) {
		syntax::free_document_symbols(&st.symbols, mem);
		return;
	}
	@pool() {
		String src = ed.text(tmem);
		if (st.tree.dirty || !st.tree.primary) st.tree.reparse(st.engine, src);
		st.tree.extract_symbols(src, mem, &st.symbols);
	};
}

<* Render the compact breadcrumbs bar above a document pane showing path and current enclosing symbol. *>
fn void render_breadcrumbs_bar(Workspace* self, Cx* cx, Theme* t, Tab* tab) @private {
	if (!tab || !tab.syntax) return;
	kit::Editor* ed = tab.editor.get(cx)!!;
	ensure_tab_symbols(tab, ed);
	sz sym_idx = syntax::find_enclosing_symbol(tab.syntax.symbols.array_view(), ed.caret());
	String rel = display_path(tab.path, self.root_dir);

	cx.@div(
		{
			.flex = ROW,
			.align = CENTER,
			.h = 22,
			.px = t.space * 2,
			.gap = t.space,
			.bg = t.background,
		}
	) {
		cx.icon(kit::file_icon(rel), { .w = 11, .color = t.muted });
		cx.text(rel, { .color = t.muted, .font_size = t.font_size.sm, .ellipsis = true });
		if (sym_idx >= 0) {
			syntax::DocumentSymbol* sym = &tab.syntax.symbols[sym_idx];
			cx.icon(Lucide.CHEVRON_RIGHT, { .w = 10, .color = t.muted });
			Style sym_btn = {
				.flex = ROW,
				.align = CENTER,
				.gap = t.space,
				.px = t.space,
				.py = 1,
				.rounded = t.radius.sm,
				.hover = { .bg = t.hover },
				.cursor = POINTER,
			};
			kit::@tooltip(cx, "Go to Symbol in File") {
				headless::@button(cx, sym_btn, cx.on_click(&Workspace.open_symbol_picker)) {
					cx.icon(symbol_kind_icon(sym.kind), { .w = 11, .color = t.primary });
					cx.text(sym.name, { .color = t.text, .font_size = t.font_size.sm, .nowrap = true });
				};
			};
		} else if (tab.syntax.symbols.len() > 0) {
			cx.box({ .grow = 1 });
			Style sym_btn = {
				.flex = ROW,
				.align = CENTER,
				.gap = t.space,
				.px = t.space,
				.py = 1,
				.rounded = t.radius.sm,
				.hover = { .bg = t.hover },
				.cursor = POINTER,
			};
			headless::@button(cx, sym_btn, cx.on_click(&Workspace.open_symbol_picker)) {
				cx.icon(Lucide.LIST, { .w = 11, .color = t.muted });
				cx.textf(
					"%d symbols",
					tab.syntax.symbols.len(),
					style: { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true }
				);
			};
		}
	};
	cx.box({ .h = 1, .bg = t.border });
}

<* Map a `SymbolKind` to a Lucide icon for the symbol picker and breadcrumbs bar. *>
fn Icon symbol_kind_icon(syntax::SymbolKind kind) {
	switch (kind) {
		case FUNCTION:
		case METHOD:
		case MACRO: return qbui::icon(Lucide.SQUARE_FUNCTION);
		case STRUCT: return qbui::icon(Lucide.BOX);
		case ENUM: return qbui::icon(Lucide.LIST);
		case INTERFACE: return qbui::icon(Lucide.BRACES);
		case CONSTANT: return qbui::icon(Lucide.HASH);
		case HEADING: return qbui::icon(Lucide.TYPE);
		case KEY: return qbui::icon(Lucide.TAG);
	}
}

fn void jump_to_nav_location(Workspace* self, Cx* cx, String target_path, sz offset) @private {
	self.nav.navigating = true;
	defer self.nav.navigating = false;
	if (!self.open_file(cx, target_path)) return;
	Tab* tab = self.active_tab();
	if (!tab) return;
	tab.editor.@change(cx ; kit::Editor* ed) {
		sz clamped = math::clamp(offset, (sz)0, ed.buffer.text.len());
		ed.select(clamped, clamped);
	};
	cx.focus(tab.editor);
}

fn void clear_nav_list(List{NavLocation}* list) @private {
	foreach (&loc : *list) {
		if (loc.path.ptr) loc.path.free(mem);
	}
	list.clear();
}
