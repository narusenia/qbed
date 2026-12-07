// Reusable modal confirmation prompt built on qbui::kit::@dialog.
module kit_candidates;
import qbui, qbui::kit;

<* Default width of a confirmation prompt dialog, in logical pixels. *>
const float CONFIRM_DIALOG_WIDTH = 380;

<* Labels, actions and optional width for `confirm_dialog`. *>
struct ConfirmDialogOptions {
	String title;
	String message;
	String confirm_label; // primary action on the right (default "OK")
	String cancel_label; // neutral dismiss action (default "Cancel")
	String discard_label; // optional destructive action placed on the far left (empty = hidden)
	On on_confirm;
	On on_cancel;
	On on_discard;
	float width; // 0 = CONFIRM_DIALOG_WIDTH
}

<*
 Render a modal confirmation prompt with a title, body message, optional left-aligned destructive action, and
 right-aligned
 cancel and confirm buttons. Pressing Escape sends `opts.on_cancel`.
*>
fn void confirm_dialog(Cx* cx, ConfirmDialogOptions opts) {
	Theme* t = cx.theme();
	String confirm = opts.confirm_label.len ? opts.confirm_label : "OK";
	String cancel = opts.cancel_label.len ? opts.cancel_label : "Cancel";
	float width = opts.width ?: CONFIRM_DIALOG_WIDTH;

	kit::@dialog(cx, opts.title, opts.on_cancel, width: width) {
		if (opts.message.len) {
			cx.text(opts.message, { .color = t.muted, .font_size = t.font_size.md });
		}
		cx.@div({ .flex = ROW, .align = CENTER, .gap = t.space * 2, .pt = t.space }) {
			if (opts.discard_label.len) {
				kit::button(cx, opts.discard_label, opts.on_discard, DANGER);
			}
			cx.box({ .grow = 1 });
			kit::button(cx, cancel, opts.on_cancel, GHOST);
			kit::button(cx, confirm, opts.on_confirm, PRIMARY);
		};
	};
}
