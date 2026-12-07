-- Tree-sitter C3 grammar as a static library, compiled directly from pre-generated src/parser.c + src/scanner.c.
local src, out = c3ro.source_dir:gsub("\\", "/"), c3ro.out_dir
local f = assert(io.open(out .. "/CMakeLists.txt", "w"))
f:write(string.format([[
cmake_minimum_required(VERSION 3.13)
project(tree_sitter_c3 LANGUAGES C)
add_library(tree_sitter_c3 STATIC "%s/src/parser.c" "%s/src/scanner.c")
target_include_directories(tree_sitter_c3 PRIVATE "%s/src")
set_target_properties(tree_sitter_c3 PROPERTIES C_STANDARD 11 POSITION_INDEPENDENT_CODE ON)
]], src, src, src))
f:close()

local configure = {
	"-S", out,
	"-B", out .. "/b",
	"-DCMAKE_BUILD_TYPE=Release",
	"-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0",
}
if c3ro.target.os == "windows" then configure[#configure + 1] = "-DCMAKE_C_FLAGS_INIT=/GS-" end
c3ro.run("cmake", configure)
c3ro.run("cmake", { "--build", out .. "/b", "--parallel", "--config", "Release", "--target", "tree_sitter_c3" })

local lib = c3ro.target.os == "windows" and out .. "/b/Release/tree_sitter_c3.lib" or out .. "/b/libtree_sitter_c3.a"
return {
	provides = "tree_sitter_c3",
	version = "13.0.1",
	sources = {},
	linked_libs = { lib },
	link = { "tree_sitter_c3" },
}
