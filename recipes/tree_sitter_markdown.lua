-- Tree-sitter Markdown block and inline grammars as static libraries from pre-generated C sources.
local src, out = c3ro.source_dir:gsub("\\", "/"), c3ro.out_dir
local f = assert(io.open(out .. "/CMakeLists.txt", "w"))
f:write(string.format([[
cmake_minimum_required(VERSION 3.13)
project(tree_sitter_markdown LANGUAGES C)
add_library(tree_sitter_markdown STATIC
	"%s/tree-sitter-markdown/src/parser.c"
	"%s/tree-sitter-markdown/src/scanner.c")
target_include_directories(tree_sitter_markdown PRIVATE "%s/tree-sitter-markdown/src")
set_target_properties(tree_sitter_markdown PROPERTIES C_STANDARD 11 POSITION_INDEPENDENT_CODE ON)

add_library(tree_sitter_markdown_inline STATIC
	"%s/tree-sitter-markdown-inline/src/parser.c"
	"%s/tree-sitter-markdown-inline/src/scanner.c")
target_include_directories(tree_sitter_markdown_inline PRIVATE "%s/tree-sitter-markdown-inline/src")
set_target_properties(tree_sitter_markdown_inline PROPERTIES C_STANDARD 11 POSITION_INDEPENDENT_CODE ON)
]], src, src, src, src, src, src))
f:close()

local configure = {
	"-S", out,
	"-B", out .. "/b",
	"-DCMAKE_BUILD_TYPE=Release",
	"-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0",
}
if c3ro.target.os == "windows" then configure[#configure + 1] = "-DCMAKE_C_FLAGS_INIT=/GS-" end
c3ro.run("cmake", configure)
c3ro.run("cmake", {
	"--build", out .. "/b", "--parallel", "--config", "Release",
	"--target", "tree_sitter_markdown", "tree_sitter_markdown_inline",
})

local lib_block = c3ro.target.os == "windows"
	and out .. "/b/Release/tree_sitter_markdown.lib"
	or out .. "/b/libtree_sitter_markdown.a"
local lib_inline = c3ro.target.os == "windows"
	and out .. "/b/Release/tree_sitter_markdown_inline.lib"
	or out .. "/b/libtree_sitter_markdown_inline.a"
return {
	provides = "tree_sitter_markdown",
	version = "0.5.4",
	sources = {},
	linked_libs = { lib_block, lib_inline },
	link = { "tree_sitter_markdown", "tree_sitter_markdown_inline" },
}
