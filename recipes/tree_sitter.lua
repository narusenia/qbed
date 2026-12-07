-- Tree-sitter runtime as a static library; C3 bindings live in src/syntax/ts.c3.
local src, out = c3ro.source_dir, c3ro.out_dir
local configure = {
	"-S", src,
	"-B", out .. "/b",
	"-DCMAKE_BUILD_TYPE=Release",
	"-DBUILD_SHARED_LIBS=OFF",
	"-DAMALGAMATED=ON",
	"-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0",
}
-- without stack cookies: their handler comes from msvcrt.lib and clashes with the vcruntime.lib c3c links
if c3ro.target.os == "windows" then configure[#configure + 1] = "-DCMAKE_C_FLAGS_INIT=/GS-" end
c3ro.run("cmake", configure)
c3ro.run("cmake", { "--build", out .. "/b", "--parallel", "--config", "Release", "--target", "tree-sitter" })

local lib = c3ro.target.os == "windows" and out .. "/b/Release/tree-sitter.lib" or out .. "/b/libtree-sitter.a"
return {
	provides = "tree_sitter",
	version = "0.26.13",
	sources = {},
	linked_libs = { lib },
	link = { "tree-sitter" },
}
