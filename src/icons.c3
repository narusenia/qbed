// Inline SVG icons for qbed chrome not yet shipped in qbui's bundled IconName set.
module qbed;

// shortcut: qbui gap Bundled icon set lacks file, folder and sidebar icons, remove when qbui has it
<* Workspace chrome icons (24 x 24 strokes) used alongside qbui's IconName. *>
enum WorkspaceIcon : (String svg) {
	SIDEBAR {
		`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="3" y="4" width="18" height="16" rx="2"/><line x1="9" y1="4" x2="9" y2="20"/></svg>`
	},
}
