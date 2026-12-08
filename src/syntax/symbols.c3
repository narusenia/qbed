// Tree-sitter document symbol extractor for C3, Markdown, JSON and TOML (outline picker and breadcrumbs).
module qbed::syntax;
import qbed::ts, std::collections::list;

<* Kind of structural symbol extracted from a syntax tree. *>
enum SymbolKind : (String label) {
	FUNCTION { "fn" },
	METHOD { "method" },
	MACRO { "macro" },
	STRUCT { "struct" },
	ENUM { "enum" },
	INTERFACE { "interface" },
	CONSTANT { "const" },
	HEADING { "heading" },
	KEY { "key" },
}

<* One document symbol extracted from a parsed tree-sitter AST; `name` is allocated in the caller's allocator. *>
struct DocumentSymbol {
	String name;
	SymbolKind kind;
	sz line; // 0-based line where the symbol starts
	sz start_byte;
	sz end_byte;
}

<* Free all owned `name` strings in `symbols` (allocated in `allocator`) and clear the list. *>
fn void free_document_symbols(List{DocumentSymbol}* symbols, Allocator allocator) {
	foreach (&s : *symbols) {
		if (s.name.ptr) s.name.free(allocator);
	}
	symbols.clear();
}

<*
 Extract document symbols from `self`'s parsed tree for `source` into `out` (cleared first), allocated in `allocator`.
*>
fn void SyntaxTree.extract_symbols(&self, String source, Allocator allocator, List{DocumentSymbol}* out) {
	free_document_symbols(out, allocator);
	if (!self.primary || self.language == PLAIN || !source.len) return;
	ts::Node root = ts::tree_root_node(self.primary);
	if (ts::node_is_null(root)) return;

	switch (self.language) {
		case C3: extract_c3_symbols(root, source, allocator, out);
		case MARKDOWN: extract_markdown_symbols(root, source, allocator, out);
		case JSON: extract_json_symbols(root, source, allocator, out);
		case TOML: extract_toml_symbols(root, source, allocator, out);
		default: break;
	}
}

<*
 Return the index of the innermost symbol in `symbols` whose `[start_byte, end_byte]` covers `byte_offset`, or -1.
*>
fn sz find_enclosing_symbol(DocumentSymbol[] symbols, sz byte_offset) {
	sz best = -1;
	sz best_span = sz::max;
	foreach (i, &s : symbols) {
		if (byte_offset >= s.start_byte && byte_offset <= s.end_byte) {
			sz span = s.end_byte - s.start_byte;
			if (span <= best_span) {
				best = (sz)i;
				best_span = span;
			}
		}
	}
	return best;
}

fn String node_slice(ts::Node node, String source) @private {
	if (ts::node_is_null(node)) return "";
	uint s = ts::node_start_byte(node);
	uint e = ts::node_end_byte(node);
	if (e <= s || (sz)e > source.len) return "";
	return source[s:e - s];
}

fn ts::Node child_field(ts::Node node, String field) @private {
	return ts::node_child_by_field_name(node, field.ptr, (uint)field.len);
}

fn ts::Node find_child_of_type(ts::Node node, String wanted) @private {
	uint n = ts::node_named_child_count(node);
	for (uint i = 0; i < n; i++) {
		ts::Node c = ts::node_named_child(node, i);
		if (ts::node_type(c).str_view() == wanted) return c;
	}
	return { };
}

fn void push_symbol(
	Allocator allocator,
	List{DocumentSymbol}* out,
	String name,
	SymbolKind kind,
	ts::Node span_node
) @private {
	String trimmed = name.trim();
	if (!trimmed.len) return;
	ts::Point pt = ts::node_start_point(span_node);
	out.push(
		{
			.name = trimmed.copy(allocator),
			.kind = kind,
			.line = (sz)pt.row,
			.start_byte = (sz)ts::node_start_byte(span_node),
			.end_byte = (sz)ts::node_end_byte(span_node),
		}
	);
}

fn void extract_c3_symbols(ts::Node root, String source, Allocator allocator, List{DocumentSymbol}* out) @private {
	uint count = ts::node_named_child_count(root);
	for (uint i = 0; i < count; i++) {
		ts::Node n = ts::node_named_child(root, i);
		String kind = ts::node_type(n).str_view();
		switch (kind) {
			case "global_declaration":
				extract_c3_symbols(n, source, allocator, out);
			case "func_definition":
			case "func_declaration":
				ts::Node hdr = find_child_of_type(n, "func_header");
				if (ts::node_is_null(hdr)) break;
				String fn_name = node_slice(child_field(hdr, "name"), source);
				String method_ty = node_slice(child_field(hdr, "method_type"), source).trim();
				if (method_ty.len && fn_name.len) {
					@pool() {
						push_symbol(allocator, out, string::tformat("%s.%s", method_ty, fn_name), METHOD, n);
					};
				} else if (fn_name.len) {
					push_symbol(allocator, out, fn_name, FUNCTION, n);
				}
			case "macro_declaration":
				ts::Node hdr = find_child_of_type(n, "macro_header");
				if (ts::node_is_null(hdr)) break;
				String m_name = node_slice(child_field(hdr, "name"), source);
				String m_ty = node_slice(child_field(hdr, "method_type"), source).trim();
				if (m_ty.len && m_name.len) {
					@pool() {
						push_symbol(allocator, out, string::tformat("%s.%s", m_ty, m_name), MACRO, n);
					};
				} else if (m_name.len) {
					push_symbol(allocator, out, m_name, MACRO, n);
				}
			case "struct_declaration":
			case "bitstruct_declaration":
				String name = node_slice(child_field(n, "name"), source);
				if (!name.len) name = node_slice(find_child_of_type(n, "type_ident"), source);
				push_symbol(allocator, out, name, STRUCT, n);
			case "enum_declaration":
			case "faultdef_declaration":
			case "constdef_declaration":
				String name = node_slice(child_field(n, "name"), source);
				if (!name.len) name = node_slice(find_child_of_type(n, "type_ident"), source);
				push_symbol(allocator, out, name, ENUM, n);
			case "interface_declaration":
				String name = node_slice(child_field(n, "name"), source);
				if (!name.len) name = node_slice(find_child_of_type(n, "type_ident"), source);
				push_symbol(allocator, out, name, INTERFACE, n);
			case "const_declaration":
				String name = node_slice(child_field(n, "name"), source);
				if (!name.len) name = node_slice(find_child_of_type(n, "const_ident"), source);
				push_symbol(allocator, out, name, CONSTANT, n);
			case "typedef_declaration":
			case "alias_declaration":
				String name = node_slice(child_field(n, "name"), source);
				if (!name.len) name = node_slice(find_child_of_type(n, "type_ident"), source);
				push_symbol(allocator, out, name, STRUCT, n);
			default: break;
		}
	}
}

fn void extract_markdown_symbols(
	ts::Node node,
	String source,
	Allocator allocator,
	List{DocumentSymbol}* out
) @private {
	uint count = ts::node_named_child_count(node);
	for (uint i = 0; i < count; i++) {
		ts::Node c = ts::node_named_child(node, i);
		String kind = ts::node_type(c).str_view();
		if (kind == "atx_heading" || kind == "setext_heading") {
			ts::Node title_node = kind == "atx_heading" ? find_child_of_type(c, "inline")
				: find_child_of_type(c, "paragraph");
			String title = node_slice(title_node, source).trim();
			ts::Node span_node = ts::node_type(node).str_view() == "section" ? node : c;
			if (title.len) push_symbol(allocator, out, title, HEADING, span_node);
		} else if (kind == "section" || kind == "document") {
			extract_markdown_symbols(c, source, allocator, out);
		}
	}
}

fn void extract_json_symbols(ts::Node root, String source, Allocator allocator, List{DocumentSymbol}* out) @private {
	ts::Node obj = find_child_of_type(root, "object");
	if (ts::node_is_null(obj)) return;
	uint count = ts::node_named_child_count(obj);
	for (uint i = 0; i < count; i++) {
		ts::Node pair = ts::node_named_child(obj, i);
		if (ts::node_type(pair).str_view() != "pair") continue;
		String key = node_slice(child_field(pair, "key"), source).trim("\"");
		if (key.len) push_symbol(allocator, out, key, KEY, pair);
	}
}

fn void extract_toml_symbols(ts::Node root, String source, Allocator allocator, List{DocumentSymbol}* out) @private {
	uint count = ts::node_named_child_count(root);
	for (uint i = 0; i < count; i++) {
		ts::Node c = ts::node_named_child(root, i);
		String kind = ts::node_type(c).str_view();
		if (kind == "table" || kind == "table_array_element") {
			ts::Node key = ts::node_named_child_count(c) > 0 ? ts::node_named_child(c, 0) : (ts::Node) { };
			String name = node_slice(key, source).trim();
			if (name.len) push_symbol(allocator, out, name, KEY, c);
		} else if (kind == "pair") {
			ts::Node key = ts::node_named_child_count(c) > 0 ? ts::node_named_child(c, 0) : (ts::Node) { };
			String name = node_slice(key, source).trim();
			if (name.len) push_symbol(allocator, out, name, KEY, c);
		}
	}
}
