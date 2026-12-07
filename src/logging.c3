// Log calls of qbed, through std::core::log under the category "qbed"; QBED_LOG sets the level.
module qbed::logging;
import std::core::log, std::os::env;

<*
 The level that the QBED_LOG environment variable names: verbose, debug, info, warn or error.
 WARN when it is unset or names something else.
*>
fn LogPriority level_from_env() {
	@pool() {
		String? name = env::tget_var("QBED_LOG");
		if (catch name) return WARN;
		switch (name) {
			case "verbose": return VERBOSE;
			case "debug": return DEBUG;
			case "info": return INFO;
			case "error": return ERROR;
			default: return WARN;
		}
	};
}

<* The category of qbed's log calls, registered on first use. *>
fn LogCategory category() {
	// shortcut: registration is not thread safe, fine while the App runs on one thread
	static LogCategory qbed_category;
	static bool registered;
	if (!registered) {
		qbed_category = log::register_dynamic_category("qbed", level_from_env()) ?? log::CATEGORY_APPLICATION;
		registered = true;
	}
	return qbed_category;
}

<* Log at DEBUG, prefixed with "qbed: ". *>
macro void debug(String $fmt, ...) => log::debug("qbed: " +++ $fmt, ...$vaarg, category: category());

<* Log at INFO, prefixed with "qbed: ". *>
macro void info(String $fmt, ...) => log::info("qbed: " +++ $fmt, ...$vaarg, category: category());

<* Log at WARN, prefixed with "qbed: ". *>
macro void warn(String $fmt, ...) => log::warn("qbed: " +++ $fmt, ...$vaarg, category: category());

<* Log at ERROR, prefixed with "qbed: ". *>
macro void error(String $fmt, ...) => log::error("qbed: " +++ $fmt, ...$vaarg, category: category());
