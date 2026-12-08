# Roadmap

qbed stayed a local repository until every step below was done; it was then published at `github.com/narusenia/qbed` (2026-12-08), taking qbui v0.8.0 by a git dependency, with CI on macOS, Linux and Windows.

| Step | Status | Content | Done when |
|---|---|---|---|
| 1 | Done | One file: open a file given on the command line or from the file dialog, edit it in the kit's `Editor`, save it (Cmd/Ctrl+S), show whether it is modified in the title, ask before closing with unsaved changes | qbed edits and saves its own `src/main.c3` |
| 2 | Done | Workspace: a folder given on the command line; a file tree in a left panel (folders fold, a click opens the file); open files in tabs, with modified marks and a close button; icons from qbui's bundled set once qbui has it | qbed opens its own folder and moves between several files |
| 3 | Done | Command palette (Cmd/Ctrl+Shift+P) listing every command with its key, and file search (Cmd/Ctrl+P) by fuzzy match over the workspace's files | Every menu command can also be run from the palette |
| 4 | Done | Syntax colors with tree-sitter for C3, Markdown, JSON and TOML, built by a c3ro recipe | qbed's and qbui's sources are colored correctly, block comments included |
| 5 | Done | C3 language server: diagnostics, completion, go to definition, hover | Errors show in the gutter as c3c reports them, and go to definition jumps across files |
| 6 | Done | Docking by drag of the panels, once qbui has it | The layout is restored at the next launch |
| 7 | Done | Settings files: user-editable JSONC `themes.json` and `keymap.json` under the OS config folder, C3 constants as defaults, non-crashing error reporting, and live reload on change | Editing `themes.json` or `keymap.json` updates themes, syntax colors and key bindings live without crashing on bad files |
| 8 | Done | Find & Replace (whole word, cached match counts, replace / replace all) and workspace-wide Project Search panel (`Cmd/Ctrl+Shift+F`) | Replacing matches in a file and jumping across workspace search results both work and are tested |
| 9 | Done | Workspace file watching (external change reload & conflict prompt) and file tree operations (refresh, create, rename, delete) | External edits reload clean tabs, warn on dirty tabs, and files can be created, renamed and deleted from the workspace |
| 10 | Done | Whitespace / tab visualization, code editing actions (comment toggle, line move/duplicate, select next occurrence, indent/outdent), `settings.json` (font, size, tab width, wrap, whitespace, format on save), font zoom, session restore and multi-file CLI args | Tab characters and whitespace can be visualized, editor settings live-reload from `settings.json`, and reopening restores folder and tabs |
| 11 | Done | Document symbols / outline (`Cmd/Ctrl+Shift+O`), breadcrumbs bar, navigate back/forward history, multi-definition picker and LSP restart / polish | Jumping to tree-sitter symbols, navigating back/forward, picking among multiple definitions and restarting `ccu-lsp` all work |
| 12 | Done | Task & formatter runner (`c3fmt`, `c3ro test`, `c3ro build`), virtualized Output panel with clickable error lines, Problems filtering, tab QoL (`Save All`, large-file guard) and lightweight Git status / diff gutter | Running tests/formatters streams into Output with clickable locations and Git branch + diff markers show in the editor |
| 13 | Done | Everyday coding polish: matching bracket highlight & jump (`Ctrl+M`), selection occurrence tint, delete/join/sort lines, LF/CRLF & indentation/selection status pills, workspace-wide Go to Symbol (`Cmd/Ctrl+T`), open-tab Quick Open boost, and Project Search path filters & Replace in Files | Bracket matching, line transforms, workspace symbol jumps and filtered Replace in Files work end-to-end and are tested |
| 14 | Done | LSP refactoring & everyday workflow: multi-file `WorkspaceEdit` applier, Rename Symbol (`F2`), Quick Fix / Code Actions (`Cmd/Ctrl+.`), Signature Help (`Cmd/Ctrl+Shift+Space`), Insert Line Below/Above, case transforms, configurable `show_indent_guides`, and persistent Recent Folders & Files (`File: Open Recent…`) | Multi-file LSP edits, code action quick fixes, signature help, line/case actions, indent guide settings and recent history all work and are tested |

## Look

- qbed's light and dark themes (including syntax palettes) and its keymap load from JSONC settings files (`themes.json` and `keymap.json`) in the OS config folder, with the C3 constants as defaults when a file or key is missing (see `docs/adr/0001-settings-files.md`).
- The look is Zed-like: dense, quiet colors, thin borders, one accent color.

## Notes

- Languages: syntax colors for C3, Markdown, JSON and TOML; the language server for C3 only.
- tree-sitter and its grammars live in qbed; the language server client is in `qbui::kit::lsp`.
