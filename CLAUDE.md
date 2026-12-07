# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
python3 test_bujo.py                                           # all tests
python3 -c "import test_bujo as t; t.test_path_round_trip()"   # one test
./install                                                      # deploy + restart the shell
```

Plugin checks the Omarchy developer guide requires, both expected to exit clean:

```bash
omarchy-plugin-validate ~/.config/omarchy/plugins/io.github.jonashan.bujo
mkdir -p /tmp/qmlimports && ln -sfn /usr/share/omarchy/shell /tmp/qmlimports/qs
qmllint -I /tmp/qmlimports plugin/*.qml
```

`qmllint` ships with Qt 6 and is often not on `PATH` (look in the Qt 6 `bin`
directory). It cannot resolve `qs.Commons` / `qs.Ui` on its own — the shell
normally supplies those through its own import interception, so the symlinked
import root stands in. Remaining warnings about members "not found on type
QObject" are unavoidable: `Loader.item` is typed `QObject`, so anything reached
through it is unresolvable statically. First-party plugins produce the same.

## Architecture

**The section contract is the whole design.** `bujo` owns exactly one heading
in a daily note — `## Todo` — appending it at the bottom if absent, and reads
**only** the lines between that heading and the next `## ` or EOF. This is why
there is no YAML parser and no markdown parser: frontmatter, journal prompts
and checkboxes elsewhere in the note are invisible by construction, so vaults
full of unrelated `- [ ]` lines need no filtering. `## Log` (notes) follows the
same rule. Two tests guard this boundary, including one that hand-types a
checkbox into `## Log` and asserts it never reaches the todo list — treat them
as load-bearing.

**`bujo` (Python, stdlib only) is the only thing that writes markdown.**
Everything else is a view over it, and there are three: the bar widget, the
panel, and whatever reads the files later (Obsidian, grep, an AI). Keep it that
way — front-ends are disposable, the files are not.

**Every mutation goes through `append_to_section` or a verified in-place line
rewrite.** A `ref` is `path:line:sha1[:8]`; `resolve_ref` re-hashes the target
line and refuses on mismatch, because Obsidian may have edited the file under a
live panel and shifted the lines. Never add a write path that skips this.

**Daily-note location is one `{{date:FORMAT}}` pattern**, not a reader for each
Obsidian daily-note plugin — one setting covers core Daily notes, Periodic
Notes and journals users alike. `path_matcher` compiles that pattern into a
regex that reads a date back out of a path; resolution is last-wins, so the
filename beats a folder that disagrees, and an unreadable month-name folder
falls back to the numeric month rather than dropping notes off the dangling
radar. Month names render from a fixed English table — never `date +%B`, which
yields localised names under a non-English `LC_TIME` and silently forks the
journal tree into a parallel directory.

**Liveness is pushed, not polled.** Every mutating command calls
`notify_shell()`, which pings the plugin's IPC target so a capture from the
palette appears immediately. The bar's own timer (30s closed, 1s while the
panel is open) is only a fallback for the one case with nothing to ping: a box
ticked inside Obsidian. Polling rather than watching is deliberate — an inotify
watch on a file breaks when that file is replaced by `rename()`, which is
exactly what the atomic writes do.

**Toggles, not one-way transitions.** `done`, `drop` and `move` all reverse on
a second press.

**Settling a migration settles it at the target.** `done`, `drop` and undoing a
move all route through `clear_copy_at_target`, which removes the copy the
migration left — but only while that copy is still open, since one already
completed or edited there is somebody's work. It returns the index to carry on
with, because a target that resolves to the same note deletes a line above the
one the caller is about to rewrite. Any new verb that settles a `[>]` line has
to go through it, or it leaves an orphan open task on a future day.

**Settings are three CLI commands, not a QML TOML editor.** `config get`,
`config check` and `config set` are the panel's whole view of
`~/.config/bujo/config.toml` — QML never opens it. `check` reuses
`path_matcher` / `path_to_date` and the vault and Templater guards and returns
`{ok, note}` per field, so the settings page renders verdicts it did not
reach; `check key=value ...` judges a draft that has not been saved, which is
how Templater turns red while it is still being typed. `set` rewrites the
whole file through `write_config`, so saves are queued rather than run in
parallel — two read-modify-writes in flight lose one.

**`vault` and `path` default to empty, and empty is guarded.** `Path("")`
expands to `"."`, a real directory that passes `is_dir()` — unguarded, an unset
vault would quietly write todos into whatever directory bujo ran in, so
`vault_error` and `path_error` treat blank as its own answer and `load_config`
refuses before anything resolves. Do not give either a "sensible" default:
a wrong guess that resolves is worse than a blank that says so.

**Browsing is `omarchy-file-select`, not a picker of ours.** `config pick`
shells out to Omarchy's portal-backed chooser and converts what comes back —
`~` put back for `vault`, vault-relative (or refused) for `template_file` —
because the conversion is a fact about the setting, not about the dialog. The
chooser is another window, so the layer-shell panel loses focus and closes;
Panel.qml runs it as a `Process` and calls `open()` in `onExited`, and
`settingsOpen` survives the close, so the page comes back where it was.

**The panel has one cursor and two axes.** `PanelKeyCatcher` delivers both:
`dy` walks the rows, `dx` walks the days (`h`/`l` and the arrows were arriving
and being discarded before the day view existed). A past day is one plain list
-- `todoRows` switches to `dayTodos` and the TODAY/DANGLING split disappears,
because "dangling" is a relationship to today. `taskRow`'s `globalIndex` has to
know which of the two shapes it is in, or the cursor lands on the wrong row.
`actionable` is `todoRows` plus `dayNotes`, in that order, because that is the
order they are drawn in — the log delegate's `globalIndex` counts from
`todoRows.length`, and the two orders have to stay the same one.

**The edit field lives below the lists, not inside a row.** Every list in the
panel is a JS array reassigned by the one-second refresh, so its Repeater
rebuilds every delegate — a `TextField` in a row would be destroyed mid-word.
The row keeps its cursor highlight while the field is open, which is the better
read anyway. `PanelKeyCatcher.blocked` has to include `editRow !== null` or the
field never receives a letter, and focus is taken in `Qt.callLater` because the
field is only just visible and an invisible item takes no focus.

**The calendar buys a month in one call.** `bujo days YYYY-MM --json` walks the
tree once and returns per-day counts; `list --day` per cell would be thirty
processes for one grid. `walk_days` is the only reader that counts notes and
todos together, and it reports days that have only a note — the grid has to
know those exist. Colour is the point of that grid rather than the dates: an
open todo on a past day is `urgent`, today's is `accent`.

**The week board is `move` with a pointer.** `w` swaps the list for seven
columns from one `list --week` scan; dropping a card (or Ctrl+h/l) is
`bujo move ref DAY`, so the origin keeps its `[>]` and nothing new writes
markdown. Only open cards drag — re-moving a `[>]` would orphan its copy.
The drag is a ghost owned by `WeekView`, not the card, and the panel holds
`weekRows` while one is in the air: the refresh rebuilds every card, the
pressed one included.

**Notes are records, not decisions — but they are editable.** `notes_in` earned
its `ref` when `edit` arrived: a ref exists so a write can be verified, and
there is now a write that reaches a log line. It still returns no status, and
`act()` refuses `done` / `drop` / `move` on a row without one. Do not give a
note a status to make some verb fit; that is the difference between the two
sections, and the file is where it is recorded.

**`edit` decides todo-or-note by section, never by the shape of the line.** A
checkbox hand-typed into `## Log` matches `TASK_RE` perfectly, and reading it
as a task would write a second box in front of the one the panel had already
shown. The section contract answers this question everywhere else; it answers
it here too. `edit` keeps the status box, the ✅ stamp and the `→` link — they
are what a line records about itself, not what it says — and it deliberately
does *not* go through `clear_copy_at_target`: editing a `[>]` line breaks the
text tying it to its copy, and "a copy that no longer matches is somebody's
work, left alone" is already `remove_open_copy`'s rule.

**`open` asks the desktop which app, and never a setting.** `obsidian://open?path=`
opens the note *inside* its vault, with the links and the daily-note plumbing;
handing `xdg-open` the plain path opens a loose copy of the file. The one thing
worth asking is whether anything answers for the scheme, so `xdg-mime` answers
it — nothing registered means no Obsidian, and the path goes to whatever handles
markdown (`omawrite` on Omarchy). The path is `quote`d because vault paths carry
spaces (`05. Journals/`) and a raw space truncates the URI where Obsidian reads
it. `ensure_note` runs first: a URI pointing at a file that is not there yet
lands on an error dialog, not a note.

Date parsing is delegated to GNU `date -d`. It handles "tomorrow", "friday",
"+3 days"; it does not do recurrence, which is the line where Tasks-plugin `🔁`
syntax would have to be adopted.

## Omarchy environment

These cost real debugging time and are not discoverable from the code.

- **Plugin QML does not hot-reload.** The running shell keeps the QML it
  started with. `Local plugin changed, reloading` in the log refers to the
  plugin *registry*, not live widgets — copying files over a running shell
  changes nothing. `./install` restarts the shell for this reason; do not
  remove that.
- **Never run `omarchy-refresh-shell`.** It resets `shell.json` to Omarchy
  defaults. The reload command is `omarchy-restart-shell`.
- **`bar.run()` passes its string through `bash -lc`**, so anything containing
  a space (a ref carries the note path, which usually has one) splits into
  extra arguments. Use `Util.execArgv(argv)`. `Process.command` is already an
  argv array and safe.
- **The plugin directory must contain real files.** `omarchy-plugin-validate`
  refuses symlinks inside a plugin folder, which is why `install` copies
  instead of linking.
- **The command palette cannot host a live list.** Menu `provider` rows resolve
  from a hardcoded map in the shell's `plugins/menu/Menu.qml`; third parties
  contribute static rows only. The palette can summon the panel, not be it.
  Palette entries themselves are static JSONC in
  `~/.config/omarchy/extensions/omarchy-menu.jsonc`.
- **Hyprland keybinds are not a plugin's to register.** The plugin exposes the
  IPC target (`omarchy-shell shell toggle io.github.jonashan.bujo`); bindings
  belong in the user's `~/.config/hypr/bindings.lua`.

## UI conventions

The panel composes the shell's own kit (`Panel`, `KeyboardPanel`,
`PanelKeyCatcher`, `PanelSectionHeader`, `PanelSeparator`, `WidgetButton`), so
theming is automatic — every component binds to `Color.*`. Follow the house
rules rather than inventing: monospace only, five palette roles
(`foreground` `background` `accent` `urgent` `muted`), `cornerRadius: 0`,
state expressed as alpha on foreground rather than a new hue (the selected row
is `foreground @ 8%` with `accent` text), and `urgent` reserved for the one
thing that should bother you.

Status marks are drawn on a `Canvas` (`StatusMark.qml`) rather than set in a
Nerd Font: glyph coverage varies by font version and a missing box would be a
tofu mid-list, while a painted mark takes the palette colour.

`PanelKeyCatcher` already supplies `j/k`, arrows, Enter and Escape; only
single-letter verbs need handling in `onTextKey`. `x` is not one of them: the
catcher matches it before `onTextKey` is reached and emits `deleteRequested`
instead, so an `onTextKey` branch for it never fires and never says why. Enter
and Space arrive as `activateRequested`. Verbs that summon their own
Quickshell prompt must `root.close()` first rather than compete for keyboard
focus.

A bar widget sizes itself from its label. A widget that draws its own content
must set `fixedWidth` / `fixedHeight`, or it reports a slot smaller than it
paints and overlaps its neighbour.
