# qbed — agent guide

qbed is a code editor in the spirit of Zed, with a look of its own, written in C3 (c3c 0.8.6) with qbui. It exists to use qbui every day and find what qbui lacks.

## Where things are

- Plan: `docs/roadmap.md`; decisions: `docs/adr/`
- What qbui lacks or gets wrong: `docs/qbui-gaps.md`
- qbui: a c3ro git dependency on a release tag (`c3ro.json`); `.agents/` and the docs below expect a qbui checkout at `../qbui`. To try an unreleased qbui, point the dependency at `../qbui/libs/qbui` with `"path"` locally and do not commit it. Its docs are the API reference: `../qbui/docs/reference/README.md`, and its examples (`../qbui/examples/editor`, `../qbui/examples/components`)
- Agent skills and rules: `.agents/` links to qbui's (`../qbui/.agents/`); `.claude/` only holds symlinks into `.agents/`

## Rules

- **Do not edit `../qbui`.** When qbui cannot do what qbed needs, or does it wrong, add an entry to `docs/qbui-gaps.md` right away (what qbed tried, what happened, what it expected, the smallest code that shows it) and go on with something else, or with a workaround marked `// shortcut: qbui gap <title>, remove when qbui has it`. qbui is changed separately and qbed picks it up from its next release tag.
- **C3 code**: read the `c3` skill (`.agents/skills/c3/SKILL.md`) before writing C3, and follow `.agents/rules/c3.md` and `.agents/rules/style.md` (the parts about qbui members apply to qbed's sources). Do not guess syntax or APIs from C or other languages; check the skill references, qbui's reference, or `lib/std` of the installed c3c.
- **Kit candidates**: a part other applications could use (a file tree, a tab strip, a command palette, fuzzy matching, a confirmation prompt) goes in its own file under `src/kit_candidates/`, takes no qbed type, styles itself from the theme or a look, and gets its own tests. List it under "Kit candidates" in `docs/qbui-gaps.md`; it is moved into qbui's kit later and qbed then uses the kit's version.
- **Build on qbui's kit**: the editor is the kit's `Editor` with `TextLook`; panels, lists, menus and dialogs come from the kit or `kit::headless`. qbed gives them its own look through themes and looks, not by writing its own controls, unless the kit has none.
- **Tools and tasks**: mise (`mise.toml`). `mise run test` (tests, then the format check), `mise run fmt`, `mise run run`. Without mise: `c3ro -q test`, `c3ro -q fmt`, `c3ro run`.
- **Platforms**: macOS, Linux and Windows. Keep platform code out of qbed; it goes through qbui. Before a commit that touches more than one file, run `mise run test`.
- **Tests**: new logic gets a unit test in `test/`, driving qbui's `App` without a window the way `../qbui/libs/kit/test/editor_test.c3` does.
- **Git**: published at `github.com/narusenia/qbed`; CI runs `mise run test` on macOS, Linux and Windows and must pass. Commit straight to `main`. Conventional Commits prefix, one English line, one logical unit per commit, no attribution lines.
- **Language**: everything in English (docs, code, comments, commit messages).
- **Docs consistency**: when a piece of work changes the plan, update `docs/roadmap.md`; record a decision with reasons as an ADR in `docs/adr/` (`NNNN-short-name.md`).
