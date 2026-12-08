module qbed_test_util;
import std::io::path, std::time;

ulong temp_seq @private;

// Return a per-run unique directory path under the OS temp folder so concurrent test processes never collide.
fn path::Path unique_temp_dir(String prefix) {
	ulong salt = (ulong)clock::now() ^ ((ulong)(uptr)&temp_seq * 2654435761);
	String dir_name = string::tformat("%s_%x_%d", prefix, salt, ++temp_seq);
	return path::temp_directory(tmem)!!.tappend(dir_name)!!;
}
