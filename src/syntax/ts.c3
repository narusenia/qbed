// The part of the tree-sitter C API (tree_sitter/api.h) and grammar entry points that qbed uses.
module qbed::ts;

alias Language = void*;
alias Parser = void*;
alias Tree = void*;
alias Query = void*;
alias QueryCursor = void*;

struct Point {
	uint row;
	uint column;
}

struct Range {
	Point start_point;
	Point end_point;
	uint start_byte;
	uint end_byte;
}

struct InputEdit {
	uint start_byte;
	uint old_end_byte;
	uint new_end_byte;
	Point start_point;
	Point old_end_point;
	Point new_end_point;
}

struct Node {
	uint[4] context;
	void* id;
	Tree tree;
}

struct QueryCapture {
	Node node;
	uint index;
}

struct QueryMatch {
	uint id;
	ushort pattern_index;
	ushort capture_count;
	QueryCapture* captures;
}

enum QueryPredicateStepType : CInt {
	DONE,
	CAPTURE,
	STRING,
}

struct QueryPredicateStep {
	QueryPredicateStepType type;
	uint value_id;
}

enum QueryError : CInt {
	NONE,
	SYNTAX,
	NODE_TYPE,
	FIELD,
	CAPTURE,
	STRUCTURE,
	LANGUAGE,
}

extern fn Parser parser_new() @cname("ts_parser_new");
extern fn void parser_delete(Parser self) @cname("ts_parser_delete");
extern fn bool parser_set_language(Parser self, Language language) @cname("ts_parser_set_language");
extern fn bool parser_set_included_ranges(
	Parser self,
	Range* ranges,
	uint count
) @cname("ts_parser_set_included_ranges");
extern fn Tree parser_parse_string(
	Parser self,
	Tree old_tree,
	char* source,
	uint length
) @cname("ts_parser_parse_string");

extern fn void tree_delete(Tree self) @cname("ts_tree_delete");
extern fn void tree_edit(Tree self, InputEdit* edit) @cname("ts_tree_edit");
extern fn Node tree_root_node(Tree self) @cname("ts_tree_root_node");

extern fn uint node_start_byte(Node self) @cname("ts_node_start_byte");
extern fn uint node_end_byte(Node self) @cname("ts_node_end_byte");
extern fn Point node_start_point(Node self) @cname("ts_node_start_point");
extern fn Point node_end_point(Node self) @cname("ts_node_end_point");
extern fn bool node_is_null(Node self) @cname("ts_node_is_null");
extern fn bool node_has_error(Node self) @cname("ts_node_has_error");
extern fn ZString node_type(Node self) @cname("ts_node_type");
extern fn uint node_named_child_count(Node self) @cname("ts_node_named_child_count");
extern fn Node node_named_child(Node self, uint child_index) @cname("ts_node_named_child");
extern fn Node node_child_by_field_name(Node self, char* name, uint name_length) @cname("ts_node_child_by_field_name");

extern fn Query query_new(
	Language language,
	char* source,
	uint source_len,
	uint* error_offset,
	QueryError* error_type
) @cname("ts_query_new");
extern fn void query_delete(Query self) @cname("ts_query_delete");
extern fn uint query_pattern_count(Query self) @cname("ts_query_pattern_count");
extern fn uint query_capture_count(Query self) @cname("ts_query_capture_count");
extern fn char* query_capture_name_for_id(Query self, uint index, uint* length) @cname("ts_query_capture_name_for_id");
extern fn char* query_string_value_for_id(Query self, uint index, uint* length) @cname("ts_query_string_value_for_id");
extern fn QueryPredicateStep* query_predicates_for_pattern(
	Query self,
	uint pattern_index,
	uint* step_count
) @cname("ts_query_predicates_for_pattern");

extern fn QueryCursor query_cursor_new() @cname("ts_query_cursor_new");
extern fn void query_cursor_delete(QueryCursor self) @cname("ts_query_cursor_delete");
extern fn void query_cursor_exec(QueryCursor self, Query query, Node node) @cname("ts_query_cursor_exec");
extern fn bool query_cursor_set_byte_range(
	QueryCursor self,
	uint start_byte,
	uint end_byte
) @cname("ts_query_cursor_set_byte_range");
extern fn bool query_cursor_next_match(QueryCursor self, QueryMatch* match) @cname("ts_query_cursor_next_match");
extern fn bool query_cursor_next_capture(
	QueryCursor self,
	QueryMatch* match,
	uint* capture_index
) @cname("ts_query_cursor_next_capture");

extern fn Language language_c3() @cname("tree_sitter_c3");
extern fn Language language_markdown() @cname("tree_sitter_markdown");
extern fn Language language_markdown_inline() @cname("tree_sitter_markdown_inline");
extern fn Language language_json() @cname("tree_sitter_json");
extern fn Language language_toml() @cname("tree_sitter_toml");
