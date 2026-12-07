// Tree-sitter syntax highlighting engine for C3, Markdown (with inline and code-fence injections), JSON and TOML.
module qbed::syntax;
import qbed::ts, qbed::logging, qbui, rope, std::collections::list, std::math, std::sort;

const char[*] QUERY_C3_BYTES @private = $embed("queries/c3.scm");
const char[*] QUERY_MARKDOWN_BYTES @private = $embed("queries/markdown.scm");
const char[*] QUERY_MARKDOWN_INLINE_BYTES @private = $embed("queries/markdown_inline.scm");
const char[*] QUERY_JSON_BYTES @private = $embed("queries/json.scm");
const char[*] QUERY_TOML_BYTES @private = $embed("queries/toml.scm");

const String MD_INJECTION_QUERY @private = `(inline) @inline
(fenced_code_block
  (info_string (language) @lang)
  (code_fence_content) @content)`;

const sz MAX_MD_INJECTIONS @private = 256;

<* Supported document languages for syntax highlighting. *>
enum Language : (String display_name) {
	PLAIN { "Plain Text" },
	C3 { "C3" },
	MARKDOWN { "Markdown" },
	JSON { "JSON" },
	TOML { "TOML" },
}

<* Semantic highlight categories mapped from tree-sitter captures to theme colors. *>
enum TokenKind {
	PLAIN,
	COMMENT,
	DOC_COMMENT,
	KEYWORD,
	TYPE,
	FUNCTION,
	STRING,
	ESCAPE,
	NUMBER,
	CONSTANT,
	ATTRIBUTE,
	PROPERTY,
	MODULE,
	OPERATOR,
	PUNCTUATION,
	HEADING,
	EMPHASIS,
	STRONG,
	LINK,
}

<* Syntax colors for one theme, indexed semantically by TokenKind. *>
struct SyntaxPalette {
	Color comment;
	Color doc_comment;
	Color keyword;
	Color type;
	Color function;
	Color string;
	Color escape;
	Color number;
	Color constant;
	Color attribute;
	Color property;
	Color module_name;
	Color operator;
	Color punctuation;
	Color heading;
	Color emphasis;
	Color strong;
	Color link;
}

<* A non-overlapping highlighted byte range within a queried slice, tagged with its semantic TokenKind. *>
struct TokenSpan {
	sz start;
	sz end;
	TokenKind kind;
}

<* Return the color for `kind` in `self`, or zero for PLAIN (meaning default editor text color). *>
fn Color SyntaxPalette.color(&self, TokenKind kind) {
	switch (kind) {
		case PLAIN: return { };
		case COMMENT: return self.comment;
		case DOC_COMMENT: return self.doc_comment;
		case KEYWORD: return self.keyword;
		case TYPE: return self.type;
		case FUNCTION: return self.function;
		case STRING: return self.string;
		case ESCAPE: return self.escape;
		case NUMBER: return self.number;
		case CONSTANT: return self.constant;
		case ATTRIBUTE: return self.attribute;
		case PROPERTY: return self.property;
		case MODULE: return self.module_name;
		case OPERATOR: return self.operator;
		case PUNCTUATION: return self.punctuation;
		case HEADING: return self.heading;
		case EMPHASIS: return self.emphasis;
		case STRONG: return self.strong;
		case LINK: return self.link;
	}
}

<* Detect the syntax Language from a file path's basename or extension (case-insensitive). *>
fn Language language_for_path(String path) {
	if (!path.len) return PLAIN;
	String name = base_name(path);
	if (name.compare_to_ignore_case("c3ro.lock") == 0) return JSON;
	String ext = extension_of(name);
	if (!ext.len) return PLAIN;
	if (ext.compare_to_ignore_case(
		"c3"
	) == 0 || ext.compare_to_ignore_case("c3i") == 0 || ext.compare_to_ignore_case("c3t") == 0) return C3;
	if (ext.compare_to_ignore_case(
		"md"
	) == 0 || ext.compare_to_ignore_case(
		"markdown"
	) == 0 || ext.compare_to_ignore_case("mdown") == 0 || ext.compare_to_ignore_case("mkd") == 0) return MARKDOWN;
	if (ext.compare_to_ignore_case("json") == 0 || ext.compare_to_ignore_case("jsonc") == 0) return JSON;
	if (ext.compare_to_ignore_case("toml") == 0) return TOML;
	return PLAIN;
}

<* Detect a supported Language from a Markdown fenced code block info-string tag (e.g. "c3", "json", "toml"). *>
fn Language language_for_tag(String tag) {
	if (tag.compare_to_ignore_case("c3") == 0) return C3;
	if (tag.compare_to_ignore_case("json") == 0 || tag.compare_to_ignore_case("jsonc") == 0) return JSON;
	if (tag.compare_to_ignore_case("toml") == 0) return TOML;
	return PLAIN;
}

enum GrammarSlot @private {
	C3,
	MARKDOWN,
	MARKDOWN_INLINE,
	JSON,
	TOML,
}

struct CompiledGrammar @private {
	bool ready;
	ts::Language language;
	ts::Query query;
	TokenKind[] capture_kinds;
	bool[] capture_ignored;
	int[] pattern_priorities;
}

<*
 Reusable tree-sitter parser, query cursor and lazily compiled highlight queries shared across open documents.
 Initialize with `init` and release with `free`.
*>
struct SyntaxEngine {
	Allocator allocator;
	ts::Parser parser;
	ts::QueryCursor cursor;
	CompiledGrammar[GrammarSlot::len] grammars;
	ts::Query md_inject_query;
	bool md_inject_ready;
	uint md_inline_cap;
	uint md_lang_cap;
	uint md_content_cap;
}

<* Set up a SyntaxEngine using `allocator` for its metadata tables. *>
fn void SyntaxEngine.init(&self, Allocator allocator) {
	*self = { .allocator = allocator };
	self.parser = ts::parser_new();
	self.cursor = ts::query_cursor_new();
}

<* Free the parser, query cursor and every compiled tree-sitter query owned by `self`. *>
fn void SyntaxEngine.free(&self) {
	if (self.cursor) {
		ts::query_cursor_delete(self.cursor);
		self.cursor = null;
	}
	if (self.parser) {
		ts::parser_delete(self.parser);
		self.parser = null;
	}
	if (self.md_inject_query) {
		ts::query_delete(self.md_inject_query);
		self.md_inject_query = null;
	}
	foreach (&g : self.grammars) {
		if (g.query) ts::query_delete(g.query);
		if (g.capture_kinds.ptr) alloc::free(self.allocator, g.capture_kinds.ptr);
		if (g.capture_ignored.ptr) alloc::free(self.allocator, g.capture_ignored.ptr);
		if (g.pattern_priorities.ptr) alloc::free(self.allocator, g.pattern_priorities.ptr);
		*g = { };
	}
	self.md_inject_ready = false;
}

struct FenceInjection @private {
	Language language;
	ts::Tree tree;
	uint start_byte;
	uint end_byte;
}

<*
 Parsed tree-sitter syntax state for one document, including inline and fenced code block trees for Markdown.
 Initialize with `init` and release with `free`.
*>
struct SyntaxTree {
	Allocator allocator;
	Language language;
	ts::Tree primary;
	ts::Tree inline_tree;
	List{FenceInjection} injections;
	bool dirty;
}

<* Set up an empty SyntaxTree for `language` using `allocator`. *>
fn void SyntaxTree.init(&self, Allocator allocator, Language language = PLAIN) {
	*self = { .allocator = allocator, .language = language, .dirty = language != PLAIN };
	self.injections.init(allocator);
}

<* Free every tree-sitter syntax tree and injection list owned by `self`. *>
fn void SyntaxTree.free(&self) {
	clear_trees(self);
	self.injections.free();
}

<* Switch `self` to `language`, discarding any cached parse tree if the language changed. *>
fn void SyntaxTree.set_language(&self, Language language) {
	if (self.language == language) return;
	self.language = language;
	clear_trees(self);
	self.dirty = language != PLAIN;
}

<* Parse the full document `text` from scratch into `self` using `engine`. *>
fn void SyntaxTree.parse(&self, SyntaxEngine* engine, String text) {
	clear_trees(self);
	self.reparse(engine, text);
}

<* Record a buffer edit on `self` via `ts_tree_edit` so the next `reparse` reuses unchanged subtrees. *>
fn void SyntaxTree.apply_edit(&self, rope::Change change) {
	self.dirty = true;
	if (!self.primary) return;
	ts::InputEdit edit = {
		.start_byte = (uint)change.start,
		.old_end_byte = (uint)change.old_end,
		.new_end_byte = (uint)change.new_end,
		.start_point = { .row = (uint)change.start_line, .column = (uint)change.start_column },
		.old_end_point = { .row = (uint)change.old_end_line, .column = (uint)change.old_end_column },
		.new_end_point = { .row = (uint)change.new_end_line, .column = (uint)change.new_end_column },
	};
	ts::tree_edit(self.primary, &edit);
}

<* Incrementally re-parse `text` into `self` using `engine`, passing any edited `primary` tree as `old_tree`. *>
fn void SyntaxTree.reparse(&self, SyntaxEngine* engine, String text) {
	self.dirty = false;
	if (self.language == PLAIN || !engine.parser) {
		clear_trees(self);
		return;
	}

	CompiledGrammar* g = ensure_grammar(engine, grammar_for_language(self.language));
	if (!g || !g.language) {
		clear_trees(self);
		return;
	}
	ts::parser_set_included_ranges(engine.parser, null, 0);
	if (!ts::parser_set_language(engine.parser, g.language)) {
		logging::error("tree-sitter failed to set language %s", self.language.display_name);
		clear_trees(self);
		return;
	}
	ts::Tree old = self.primary;
	self.primary = ts::parser_parse_string(engine.parser, old, text.ptr, (uint)text.len);
	if (old) ts::tree_delete(old);
	clear_injections(self);
	if (self.language == MARKDOWN && self.primary) {
		parse_markdown_injections(self, engine, text);
	}
}

<*
 Collect sorted, non-overlapping TokenSpans covering byte range `[start_byte, end_byte)` (with offsets relative to
 `start_byte`) into `out`.
*>
fn void SyntaxTree.highlight_tokens(&self, SyntaxEngine* engine, sz start_byte, sz end_byte, List{TokenSpan}* out) {
	if (!self.primary || self.language == PLAIN || end_byte <= start_byte || !engine.cursor) return;
	sz len = end_byte - start_byte;
	@pool() {
		List{SpanCapture} captures;
		captures.tinit();

		CompiledGrammar* primary_g = ensure_grammar(engine, grammar_for_language(self.language));
		if (primary_g && primary_g.query) {
			collect_tree_captures(engine.cursor, primary_g, self.primary, start_byte, end_byte, 0, &captures);
		}
		if (self.inline_tree) {
			CompiledGrammar* inline_g = ensure_grammar(engine, MARKDOWN_INLINE);
			if (inline_g && inline_g.query) {
				collect_tree_captures(engine.cursor, inline_g, self.inline_tree, start_byte, end_byte, 1, &captures);
			}
		}
		foreach (&inj : self.injections) {
			if (!inj.tree || (sz)inj.end_byte <= start_byte || (sz)inj.start_byte >= end_byte) continue;
			sz a = math::max((sz)inj.start_byte - start_byte, (sz)0);
			sz b = math::min((sz)inj.end_byte - start_byte, len);
			if (a < b) {
				captures.push(
					{ .start = a, .end = b, .orig_len = uint::max, .layer = 1, .priority = 0, .kind = PLAIN }
				);
			}
			CompiledGrammar* fg = ensure_grammar(engine, grammar_for_language(inj.language));
			if (fg && fg.query) {
				collect_tree_captures(engine.cursor, fg, inj.tree, start_byte, end_byte, 1, &captures);
			}
		}
		if (!captures.len()) return;
		flatten_captures(captures.array_view(), len, out);
	};
}

<*
 Append sorted, non-overlapping `TextRun`s for byte range `[start_byte, end_byte)` (offsets relative to `start_byte`)
 colored with `palette`.
*>
fn void SyntaxTree.highlight_range(
	&self,
	SyntaxEngine* engine,
	sz start_byte,
	sz end_byte,
	SyntaxPalette* palette,
	List{TextRun}* runs
) {
	if (!self.primary || self.language == PLAIN || end_byte <= start_byte) return;
	@pool() {
		List{TokenSpan} spans;
		spans.tinit();
		self.highlight_tokens(engine, start_byte, end_byte, &spans);
		foreach (span : spans) {
			Color color = palette.color(span.kind);
			if (!color.a) continue;
			runs.push({ .start = span.start, .end = span.end, .color = color, .underline = span.kind == LINK });
		}
	};
}

<* Append sorted, non-overlapping `TextRun`s for 0-based `line` of `text` colored with `palette`. *>
fn void SyntaxTree.highlight_line(
	&self,
	SyntaxEngine* engine,
	rope::Rope* text,
	sz line,
	SyntaxPalette* palette,
	List{TextRun}* runs
) {
	if (line < 0 || line >= text.line_count()) return;
	sz start = text.line_start(line);
	sz end = line + 1 < text.line_count() ? text.line_start(line + 1) - 1 : text.len();
	self.highlight_range(engine, start, end, palette, runs);
}

struct SpanCapture @private {
	sz start;
	sz end;
	uint orig_len;
	int layer;
	int priority;
	uint pattern;
	TokenKind kind;
}

fn void clear_injections(SyntaxTree* self) @private {
	if (self.inline_tree) {
		ts::tree_delete(self.inline_tree);
		self.inline_tree = null;
	}
	foreach (&inj : self.injections) {
		if (inj.tree) ts::tree_delete(inj.tree);
	}
	self.injections.clear();
}

fn void clear_trees(SyntaxTree* self) @private {
	if (self.primary) {
		ts::tree_delete(self.primary);
		self.primary = null;
	}
	clear_injections(self);
}

fn GrammarSlot grammar_for_language(Language lang) @private {
	switch (lang) {
		case C3: return C3;
		case MARKDOWN: return MARKDOWN;
		case JSON: return JSON;
		case TOML: return TOML;
		default: return C3;
	}
}

fn ts::Language grammar_language(GrammarSlot slot) @private {
	switch (slot) {
		case C3: return ts::language_c3();
		case MARKDOWN: return ts::language_markdown();
		case MARKDOWN_INLINE: return ts::language_markdown_inline();
		case JSON: return ts::language_json();
		case TOML: return ts::language_toml();
	}
}

fn String grammar_query_source(GrammarSlot slot) @private {
	switch (slot) {
		case C3: return (String)&QUERY_C3_BYTES;
		case MARKDOWN: return (String)&QUERY_MARKDOWN_BYTES;
		case MARKDOWN_INLINE: return (String)&QUERY_MARKDOWN_INLINE_BYTES;
		case JSON: return (String)&QUERY_JSON_BYTES;
		case TOML: return (String)&QUERY_TOML_BYTES;
	}
}

fn CompiledGrammar* ensure_grammar(SyntaxEngine* engine, GrammarSlot slot) @private {
	CompiledGrammar* g = &engine.grammars[slot.ordinal];
	if (g.ready) return g;
	g.ready = true;
	g.language = grammar_language(slot);

	String src = grammar_query_source(slot);
	uint err_off = 0;
	ts::QueryError err_type = NONE;
	g.query = ts::query_new(g.language, src.ptr, (uint)src.len, &err_off, &err_type);
	if (!g.query) {
		logging::error(
			"tree-sitter query compile failed (slot %d, err %d at %d)",
			slot.ordinal,
			(int)err_type,
			err_off
		);
		return g;
	}

	uint cap_count = ts::query_capture_count(g.query);
	if (cap_count) {
		g.capture_kinds = alloc::new_array(engine.allocator, TokenKind, cap_count);
		g.capture_ignored = alloc::new_array(engine.allocator, bool, cap_count);
		for (uint i = 0; i < cap_count; i++) {
			uint name_len = 0;
			char* name_ptr = ts::query_capture_name_for_id(g.query, i, &name_len);
			String name = (String)name_ptr[:name_len];
			bool ignored = false;
			g.capture_kinds[i] = map_capture_name(name, &ignored);
			g.capture_ignored[i] = ignored;
		}
	}

	uint pat_count = ts::query_pattern_count(g.query);
	if (pat_count) {
		g.pattern_priorities = alloc::new_array(engine.allocator, int, pat_count);
		for (uint p = 0; p < pat_count; p++) {
			g.pattern_priorities[p] = pattern_priority(g.query, p);
		}
	}
	return g;
}

fn int pattern_priority(ts::Query query, uint pattern) @private {
	uint count = 0;
	ts::QueryPredicateStep* steps = ts::query_predicates_for_pattern(query, pattern, &count);
	int prio = 100;
	uint i = 0;
	while (i < count) {
		uint start = i;
		while (i < count && steps[i].type != DONE) i++;
		uint len = i - start;
		if (len == 3 && steps[start].type == STRING && steps[start + 1].type == STRING
			&& steps[start + 2].type == STRING) {
			String op = query_string(query, steps[start].value_id);
			String key = query_string(query, steps[start + 1].value_id);
			String val = query_string(query, steps[start + 2].value_id);
			if (op == "set!" && key == "priority") {
				if (try parsed = val.to_int()) prio = parsed;
			}
		}
		if (i < count) i++;
	}
	return prio;
}

fn String query_string(ts::Query query, uint id) @private {
	uint len = 0;
	char* ptr = ts::query_string_value_for_id(query, id, &len);
	return (String)ptr[:len];
}

fn void ensure_md_inject_query(SyntaxEngine* engine) @private {
	if (engine.md_inject_ready) return;
	engine.md_inject_ready = true;
	uint err_off = 0;
	ts::QueryError err_type = NONE;
	engine.md_inject_query = ts::query_new(
		ts::language_markdown(),
		MD_INJECTION_QUERY.ptr,
		(uint)MD_INJECTION_QUERY.len,
		&err_off,
		&err_type
	);
	if (!engine.md_inject_query) {
		logging::error("markdown injection query failed (err %d at %d)", (int)err_type, err_off);
		return;
	}
	uint cap_count = ts::query_capture_count(engine.md_inject_query);
	for (uint i = 0; i < cap_count; i++) {
		uint len = 0;
		char* ptr = ts::query_capture_name_for_id(engine.md_inject_query, i, &len);
		String name = (String)ptr[:len];
		if (name == "inline") engine.md_inline_cap = i;
		if (name == "lang") engine.md_lang_cap = i;
		if (name == "content") engine.md_content_cap = i;
	}
}

struct PendingFence @private {
	Language language;
	ts::Range range;
}

fn void parse_markdown_injections(SyntaxTree* self, SyntaxEngine* engine, String text) @private {
	ensure_md_inject_query(engine);
	if (!engine.md_inject_query || !engine.cursor) return;
	@pool() {
		List{ts::Range} inline_ranges;
		inline_ranges.tinit();
		List{PendingFence} fences;
		fences.tinit();

		ts::query_cursor_set_byte_range(engine.cursor, 0, 0);
		ts::query_cursor_exec(engine.cursor, engine.md_inject_query, ts::tree_root_node(self.primary));
		ts::QueryMatch match;
		while (ts::query_cursor_next_match(engine.cursor, &match)) {
			Language fence_lang = PLAIN;
			ts::Range fence_range = { };
			bool has_fence_content = false;
			for (ushort i = 0; i < match.capture_count; i++) {
				ts::QueryCapture cap = match.captures[i];
				uint s = ts::node_start_byte(cap.node);
				uint e = ts::node_end_byte(cap.node);
				if (e <= s || (sz)e > text.len) continue;
				if (cap.index == engine.md_inline_cap) {
					if (!inline_ranges.len() || s >= inline_ranges[^1].end_byte) {
						inline_ranges.push(
							{
								.start_point = ts::node_start_point(cap.node),
								.end_point = ts::node_end_point(cap.node),
								.start_byte = s,
								.end_byte = e,
							}
						);
					}
				} else if (cap.index == engine.md_lang_cap) {
					fence_lang = language_for_tag(text[s:e - s].trim());
				} else if (cap.index == engine.md_content_cap) {
					fence_range = {
						.start_point = ts::node_start_point(cap.node),
						.end_point = ts::node_end_point(cap.node),
						.start_byte = s,
						.end_byte = e,
					};
					has_fence_content = true;
				}
			}
			if (fence_lang != PLAIN && has_fence_content && fences.len() < MAX_MD_INJECTIONS) {
				fences.push({ .language = fence_lang, .range = fence_range });
			}
		}

		if (inline_ranges.len()) {
			ts::Range[] slice = inline_ranges.array_view();
			if (ts::parser_set_language(
				engine.parser,
				ts::language_markdown_inline()
			) && ts::parser_set_included_ranges(engine.parser, slice.ptr, (uint)slice.len)) {
				self.inline_tree = ts::parser_parse_string(engine.parser, null, text.ptr, (uint)text.len);
			}
			ts::parser_set_included_ranges(engine.parser, null, 0);
		}
		foreach (fence : fences) {
			CompiledGrammar* fg = ensure_grammar(engine, grammar_for_language(fence.language));
			if (!fg || !fg.language) continue;
			ts::Range r = fence.range;
			if (ts::parser_set_language(
				engine.parser,
				fg.language
			) && ts::parser_set_included_ranges(engine.parser, &r, 1)) {
				ts::Tree tree = ts::parser_parse_string(engine.parser, null, text.ptr, (uint)text.len);
				if (tree) {
					self.injections.push(
						{
							.language = fence.language,
							.tree = tree,
							.start_byte = r.start_byte,
							.end_byte = r.end_byte,
						}
					);
				}
			}
			ts::parser_set_included_ranges(engine.parser, null, 0);
		}
	};
}

fn void collect_tree_captures(
	ts::QueryCursor cursor,
	CompiledGrammar* g,
	ts::Tree tree,
	sz start_byte,
	sz end_byte,
	int layer,
	List{SpanCapture}* out
) @private {
	sz line_len = end_byte - start_byte;
	ts::query_cursor_set_byte_range(cursor, (uint)start_byte, (uint)end_byte);
	ts::query_cursor_exec(cursor, g.query, ts::tree_root_node(tree));
	ts::QueryMatch match;
	uint cap_idx = 0;
	while (ts::query_cursor_next_capture(cursor, &match, &cap_idx)) {
		ts::QueryCapture cap = match.captures[cap_idx];
		if ((sz)cap.index >= g.capture_kinds.len || g.capture_ignored[cap.index]) continue;
		uint ns = ts::node_start_byte(cap.node);
		uint ne = ts::node_end_byte(cap.node);
		if ((sz)ne <= start_byte || (sz)ns >= end_byte || ne <= ns) continue;
		sz a = math::max((sz)ns - start_byte, (sz)0);
		sz b = math::min((sz)ne - start_byte, line_len);
		if (a >= b) continue;
		int prio = (sz)match.pattern_index < g.pattern_priorities.len ? g.pattern_priorities[match.pattern_index] : 100;
		out.push(
			{
				.start = a,
				.end = b,
				.orig_len = ne - ns,
				.layer = layer,
				.priority = prio,
				.pattern = match.pattern_index,
				.kind = g.capture_kinds[cap.index],
			}
		);
	}
}

fn bool capture_beats(SpanCapture a, SpanCapture b) @private {
	if (a.layer != b.layer) return a.layer > b.layer;
	if (a.priority != b.priority) return a.priority > b.priority;
	if (a.orig_len != b.orig_len) return a.orig_len < b.orig_len;
	return a.pattern > b.pattern;
}

fn void flatten_captures(SpanCapture[] captures, sz line_len, List{TokenSpan}* out) @private {
	List{sz} pts;
	pts.tinit(captures.len * 2 + 2);
	pts.push(0);
	pts.push(line_len);
	foreach (c : captures) {
		pts.push(c.start);
		pts.push(c.end);
	}
	quicksort(pts.array_view(), &compare_sz);

	sz unique = 0;
	for (sz i = 0; i < pts.len(); i++) {
		if (unique == 0 || pts[i] != pts[unique - 1]) pts[unique++] = pts[i];
	}

	for (sz i = 0; i + 1 < unique; i++) {
		sz a = pts[i];
		sz b = pts[i + 1];
		if (a >= b) continue;
		bool found = false;
		SpanCapture best;
		foreach (c : captures) {
			if (c.start <= a && c.end >= b) {
				if (!found || capture_beats(c, best)) {
					best = c;
					found = true;
				}
			}
		}
		if (!found || best.kind == PLAIN) continue;
		if (out.len() && (*out)[^1].kind == best.kind && (*out)[^1].end == a) {
			(*out)[^1].end = b;
		} else {
			out.push({ .start = a, .end = b, .kind = best.kind });
		}
	}
}

fn TokenKind map_capture_name(String name, bool* ignored) @private {
	if (name == "spell") {
		*ignored = true;
		return PLAIN;
	}
	if (name == "none") return PLAIN;
	if (name == "comment.documentation") return DOC_COMMENT;
	if (name == "comment" || name.starts_with("comment.")) return COMMENT;
	if (name == "keyword" || name.starts_with("keyword.")) return KEYWORD;
	if (name == "type" || name.starts_with("type.")) return TYPE;
	if (name == "function" || name.starts_with("function.")) return FUNCTION;
	if (name == "string.escape" || name == "escape") return ESCAPE;
	if (name == "string" || name.starts_with("string.") || name == "character" || name == "text.literal") {
		return STRING;
	}
	if (name == "number" || name.starts_with("number.")) return NUMBER;
	if (name == "constant" || name.starts_with("constant.") || name == "boolean") return CONSTANT;
	if (name == "attribute" || name.starts_with("attribute.")) return ATTRIBUTE;
	if (name == "property" || name == "variable.member") return PROPERTY;
	if (name == "module" || name == "label") return MODULE;
	if (name == "operator") return OPERATOR;
	if (name == "punctuation" || name.starts_with("punctuation.")) return PUNCTUATION;
	if (name == "text.title") return HEADING;
	if (name == "text.emphasis") return EMPHASIS;
	if (name == "text.strong") return STRONG;
	if (name == "text.uri" || name == "text.reference") return LINK;
	if (name == "variable" || name.starts_with("variable.")) return PLAIN;
	*ignored = true;
	return PLAIN;
}

fn int compare_sz(sz a, sz b) @private => a < b ? -1 : (a > b ? 1 : 0);

fn String base_name(String path) @private {
	foreach_r (i, c : path) {
		if (c == '/' || c == '\\') return i + 1 < path.len ? path[i + 1..] : "";
	}
	return path;
}

fn String extension_of(String name) @private {
	foreach_r (i, c : name) {
		if (c == '.') return i > 0 && i + 1 < name.len ? name[i + 1..] : "";
	}
	return "";
}
