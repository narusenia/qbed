// Inline SVG icons not yet shipped in qbui's bundled IconName set.
module qbed;

// shortcut: qbui gap Bundled icon set lacks file, folder and sidebar icons, remove when qbui has it
<* Workspace chrome icons (24 x 24 strokes) used alongside qbui's IconName. *>
enum WorkspaceIcon : (String svg) {
	FOLDER {
		`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M3 7V18Q3 20 5 20H19Q21 20 21 18V9Q21 7 19 7H12L10 5H5Q3 5 3 7Z"/></svg>`
	},
	FOLDER_OPEN {
		`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M3 7V18Q3 20 5 20H18.5Q20 20 20.5 18.5L22 12Q22.3 10.5 20.8 10.5H7.2Q6 10.5 5.5 11.8L3.5 18.5"/><path d="M3 10.5V7Q3 5 5 5H10L12 7H19Q21 7 21 9V10.5"/></svg>`
	},
	FILE {
		`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M6 3H14L19 8V20Q19 21 18 21H6Q5 21 5 20V4Q5 3 6 3Z"/><path d="M14 3V8H19"/></svg>`
	},
	SIDEBAR {
		`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="3" y="4" width="18" height="16" rx="2"/><line x1="9" y1="4" x2="9" y2="20"/></svg>`
	},
}
