// Reusable custom window title bar with macOS traffic-light placement and Linux/Windows window controls.
module kit_candidates;
import qbui, std::os::env;

<* Default height of the custom title bar, matching TAB_STRIP_HEIGHT in logical pixels. *>
const float TITLE_BAR_HEIGHT = 32;

<* Left inset reserved on macOS for native traffic lights placed at MAC_TRAFFIC_LIGHTS, in logical pixels. *>
const float MAC_TRAFFIC_LIGHT_INSET = 78;

<* Top-left position of the macOS close button so 14px traffic lights center vertically inside a 32px bar. *>
const float[<2>] MAC_TRAFFIC_LIGHTS = { 12, 9 };

<* Width of each Linux/Windows window control button, in logical pixels. *>
const float WINDOW_CONTROL_WIDTH = 36;

// shortcut: qbui gap Bundled icon set lacks file, folder and sidebar icons, remove when qbui has it
<* Window control icons (24 x 24 strokes) used alongside IconName.MINUS and IconName.CLOSE. *>
enum TitleBarIcon : (String svg) {
	MAXIMIZE {
		`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="5" y="5" width="14" height="14" rx="1"/></svg>`
	},
	RESTORE {
		`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="5" y="8" width="11" height="11" rx="1"/><path d="M8 8V6Q8 5 9 5H18Q19 5 19 6V15Q19 16 18 16H16"/></svg>`
	},
}

<* Configuration for `title_bar`: workspace/document titles, platform chrome mode and window control handlers. *>
struct TitleBarOptions {
	String workspace; // primary context name (e.g. open folder or app name)
	String document; // secondary title (e.g. active file name)
	bool modified; // draws a modified dot beside `document`
	float height; // 0 = TITLE_BAR_HEIGHT
	bool mac_insets; // reserve left padding for macOS traffic lights
	bool window_controls; // draw minimize, maximize and close buttons on the right
	bool maximized; // show restore icon instead of maximize icon
	On on_minimize; // handler for Minimize; disabled when empty
	On on_maximize; // handler for Maximize/Restore; disabled when empty
	On on_close; // handler for Close; disabled when empty
}

<* The `WindowOptions.titlebar` mode for a custom title bar on the current platform. *>
fn Titlebar platform_titlebar() => env::DARWIN ? Titlebar.TRANSPARENT : Titlebar.NONE;

<* The `WindowOptions.traffic_lights` offset for a 32px custom title bar on the current platform. *>
fn float[<2>] platform_traffic_lights() => env::DARWIN ? MAC_TRAFFIC_LIGHTS : (float[<2>]) { 0, 0 };

<* Default `TitleBarOptions` populated with the current platform's traffic-light vs window-control layout. *>
fn TitleBarOptions platform_title_bar_options(
	String workspace = "",
	String document = "",
	bool modified = false,
	On on_minimize = { },
	On on_maximize = { },
	On on_close = { }
) {
	return {
		.workspace = workspace,
		.document = document,
		.modified = modified,
		.mac_insets = env::DARWIN,
		.window_controls = !env::DARWIN,
		.on_minimize = on_minimize,
		.on_maximize = on_maximize,
		.on_close = on_close,
	};
}

<*
 Render a draggable custom title bar styled from `cx.theme()`, showing `opts.workspace` and `opts.document` and either
 macOS traffic-light clearance or Linux/Windows minimize, maximize and close buttons.
*>
fn void title_bar(Cx* cx, TitleBarOptions opts) {
	Theme* t = cx.theme();
	float height = opts.height ?: TITLE_BAR_HEIGHT;

	cx.@div({ .flex = COLUMN, .bg = t.surface }) {
		cx.@div({ .flex = ROW, .align = CENTER, .h = height, .bg = t.surface, .drag = true }) {
			if (opts.mac_insets) cx.box({ .w = MAC_TRAFFIC_LIGHT_INSET });
			render_title_labels(cx, opts, t);
			cx.box({ .grow = 1 });
			if (opts.window_controls) render_window_controls(cx, opts, t, height);
		};
		cx.box({ .h = 1, .bg = t.border });
	};
}

fn void render_title_labels(Cx* cx, TitleBarOptions opts, Theme* t) @private {
	float left = opts.mac_insets ? 0 : t.space * 3;
	cx.@div({ .flex = ROW, .align = CENTER, .pl = left, .pr = t.space * 3, .gap = t.space * 1.5f }) {
		if (opts.workspace.len) {
			cx.text(opts.workspace, { .color = t.text, .font_size = t.font_size.sm, .nowrap = true });
		}
		if (opts.workspace.len && opts.document.len) {
			cx.text("—", { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
		}
		if (opts.document.len) {
			cx.text(opts.document, { .color = t.muted, .font_size = t.font_size.sm, .nowrap = true });
		}
		if (opts.modified) {
			cx.box({ .w = 6, .h = 6, .rounded = 3, .bg = t.primary });
		}
	};
}

fn void render_window_controls(Cx* cx, TitleBarOptions opts, Theme* t, float height) @private {
	cx.@div({ .flex = ROW, .align = CENTER, .h = height }) {
		render_control_button(cx, IconName.MINUS, opts.on_minimize, t, height, false);
		if (opts.maximized) {
			render_control_button(cx, TitleBarIcon.RESTORE, opts.on_maximize, t, height, false);
		} else {
			render_control_button(cx, TitleBarIcon.MAXIMIZE, opts.on_maximize, t, height, false);
		}
		render_control_button(cx, IconName.CLOSE, opts.on_close, t, height, true);
	};
}

macro void render_control_button(Cx* cx, icon, On on, Theme* t, float height, bool is_close) @private {
	bool enabled = on.envelope != null;
	Style style = {
		.w = WINDOW_CONTROL_WIDTH,
		.h = height,
		.align = CENTER,
		.justify = CENTER,
		.hover = enabled ? (Hover) { .bg = is_close ? t.danger : t.hover } : (Hover) { },
		.pressed = enabled ? (Hover) { .bg = is_close ? t.danger : t.hover } : (Hover) { },
		.cursor = enabled ? POINTER : DEFAULT,
		.fade = enabled ? 0 : 0.45f,
	};
	if (enabled) {
		cx.@div(style, on) {
			cx.icon(icon, { .w = 12, .color = t.muted });
		};
	} else {
		cx.@div(style) {
			cx.icon(icon, { .w = 12, .color = t.muted });
		};
	}
}
