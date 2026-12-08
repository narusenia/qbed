# qbed

A code editor in the spirit of [Zed](https://zed.dev), written in [C3](https://c3-lang.org) with [qbui](https://github.com/narusenia/qbui), a GPU-accelerated UI library. qbed exists to use qbui every day and find what it lacks.

![qbed editing its own source](docs/images/editor.png)

## Features

- A folder as a workspace: a file tree, files open in closable tabs with modified marks, and a confirmation before unsaved changes are lost
- A command palette (Cmd/Ctrl+Shift+P) with every command and its key, and file search (Cmd/Ctrl+P) by fuzzy match
- Syntax colors with tree-sitter for C3, Markdown, JSON and TOML
- C3 language server support through [ccu-lsp](https://github.com/narusenia/ccu-lsp): diagnostics in the gutter, completion, go to definition and hover
- Panels docked by drag, with the layout restored at the next launch
- Find in file, go to line, line wrapping, light and dark themes
- Settings in JSONC files (`themes.json`, `keymap.json`) in the OS config folder, reloaded live when they change

![The command palette](docs/images/command-palette.png)

## Build

qbed runs on macOS, Linux and Windows. The toolchain is pinned with [mise](https://mise.jdx.dev): c3c 0.8.6, [c3ro](https://github.com/narusenia/c3ro) 0.7.3 and ccu-lsp.

```sh
mise install
mise run run          # build and run qbed
mise run test         # unit tests, then the format check
```

Without mise, use `c3ro run` and `c3ro test`. Open a folder or a file by giving it on the command line:

```sh
build/qbed path/to/folder
```

On Linux, qbui needs Vulkan (`libvulkan1`), X11 and fontconfig at run time.

## Docs

- [docs/roadmap.md](docs/roadmap.md): what is done and what comes next
- [docs/adr/](docs/adr/): decisions
- [docs/qbui-gaps.md](docs/qbui-gaps.md): what qbed asked of qbui, and what has been fixed

## License

MIT, see [LICENSE](LICENSE).
