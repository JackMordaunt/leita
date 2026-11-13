# Usability driver

`tools/usability/build` builds `build/usability`, a headless, interactive
driver of the real Leita window. It runs the real `app.Host` (scan, history,
Reclaim, Trash, export, licence, updates, monitoring) and the real `view.view`
with the window's fonts, against a deterministic fixture, and reads one command
per line on stdin. An agent uses it as a person would: it looks, clicks, types
and reads what happened. Nothing is canned. It is Linux only and opens no
desktop.

```sh
tools/usability/build                       # or JM=/path/to/jm tools/usability/build
tools/usability/run --out /tmp/session-1    # then type commands, or pipe them in
tools/usability/ux start /tmp/s2; tools/usability/ux /tmp/s2 'look'   # one step per call
tools/usability/smoke                       # scripted sessions, checked on disk
```

Start it with `run`, not `build/usability` itself: `run` hides the machine's
systemd units and shortens the fixture's path (see Fixture). `ux` is `run` with
a fifo, for an agent that sends one command per tool call (`ux start DIR
[flags]`, `ux DIR 'cmd'`, `ux stop DIR`). `--out DIR` is required. The fixture is written to `DIR/fixture`, which must not
exist. The fixture is 200 MB of real files (1 MB stands for 1 GB, so the window
says "200.2 MB"); `--unit-kb 200` makes it a fifth of that. Put `--out` on
tmpfs and delete it afterwards; nothing is removed for you.

## Flags

| Flag | Meaning |
|------|---------|
| `--out DIR` | Output directory (required): `fixture/`, `step-NNN.png`, `log.jsonl`, `network.log`, `external.log`. |
| `--trial-days N` | Pro trial with N days left (1 to 30). The default, with no licence flag, is 14. |
| `--trial-ended` | The 30-day trial is over. |
| `--licensed` | A licence signed by the stub's throwaway key is installed. |
| `--locale de` | Window language: any tag the window offers (`de`, `fr`, `es`, `ja`, ...). |
| `--theme light\|dark` | Default light. |
| `--size 1280x800` | Window size in points, at least 480x360. `resize W H` changes it later. |
| `--update current\|newer\|offline` | What Updates' Check now finds: this build is the latest (default), v0.2.0 is available, or the release page is unreachable. |
| `--offline` | Activation and updates both fail to connect. |
| `--no-scan` | Open with no folder, as a first run does (answer the folder picker with `pick`). |
| `--linger yes\|no` | What `loginctl show-user` answers when Scheduled scans is switched on: `Linger=yes` (default, no note) or `Linger=no` (the "only while logged in" note). |
| `--recorder none\|installed-stopped\|running` | The recorder (`leita-journal.service`): not installed (default, no warning), installed but not running (the warning), or running. `run` puts the unit file where the app looks; `systemctl` answers to match. |
| `--unit-kb N` | Bytes per story gigabyte, in kB (default 1000). |

## Commands

One per line; `#` starts a comment. Text is "double quoted" with `\"` and `\\`.
A name is an accessible name from the outline, case-insensitive, exact before
partial, controls before text. The last words of the line may be `#N`.

| Command | Does |
|---------|------|
| `look` | Writes `DIR/step-NNN.png` and prints its path and an outline of the screen. |
| `click "name" [#N]`, `double-click`, `right-click` | By accessible name, or by tag. |
| `click-at X Y`, `hover "name"`, `hover-at X Y` | By point. Hover pauses 0.75 s so tooltips show. |
| `type "text"` | Into the focused field. `key Enter` submits. |
| `key CHORD` | `Tab`, `Shift+Tab`, `Ctrl+F`, `Escape`, `Enter`, `Space`, `Down`, `Page_Down`, `F5`, `A`, `1`, `Ctrl+Shift+Z`. |
| `scroll "name" DY` | Notches over the named thing; positive is down. |
| `drag "name" DX DY` | Press, move in four steps, release. |
| `wait SECONDS` | Advances simulated time (a scan, an export, a toast). |
| `resize W H` | Resizes the window. |
| `pick "path"`, `pick`, `pick-cancel` | Answer a native file dialog (below). |
| `say "thought"` | Think-aloud; logged only. |
| `done "summary"`, `give-up "reason"` | End the session. |

If several controls share a name, nothing is clicked and the matches are listed
as `#1`, `#2`, ...; repeat the command with an index (`click "Close" #2`). If
nothing matches, the closest names are printed. A control that is clipped,
scrolled out of view or under a dialog is reported, not clicked.

After every command the driver advances 1/60 s frames until nothing is pending:
no scan walking, no animation asking for a frame, and the picture unchanged for
a few frames and 150 ms of real time (frame cap 600). It then prints the
command's result, the simulated time, any dialog, notice and focus, and what
changed since the last step (up to 10 added and 6 removed lines). `look` prints
everything.
Notices and toasts are collected every 50 ms while the window settles, so one
that expires before the picture holds still is still reported, with its actions
and how long it showed: `notice: "Saved report to ..." [Locate] [Dismiss] (gone
after 5 s)`, or `(showing)` if it is still up. `focus: (unnamed element)` means
something has the keyboard focus that has no semantics a screen reader could read.

## The outline

Built from the semantics tree a screen reader reads, in reading order, so a
persona with no sight can work from it alone:

```
== window "home — Leita" 1280x800, light theme, locale en ==
focus: button "Menu"
-- on top of the window --
menu "Menu"
  menu item "Export"  @1080,140 180x30
heading L1 "Leita"  @60,20 50x30
button "Menu" #1/2 [expanded, focused]  @1230,20 30x30
list "View"
  button "Reclaim" [selected]  @280,120 90x30
checkbox "Projects/webapp/node_modules" hint="Modified 3 months ago" [checked]  @20,310 220x40
text field "Licence to add" value="LEITA-USABILITY-KEY" [invalid, focused]  @420,160 450x30
```

Each control line is role, quoted name, `#k/n` when the name is shared,
`value=`, `hint=` (the accessible description), states in brackets (checked,
mixed, selected, expanded, collapsed, disabled, readonly, required, invalid,
busy, current, focused) and `@x,y WxH` rounded to 10 px. Whatever floats over the
window (menu, popover, toast) is listed first under `-- on top of the window --`.
With a modal dialog open only the dialog is listed, as its own `DIALOG`.
Lists and tables show their first 12 rows, then `… N more rows not listed`;
controls outside the window are counted in a closing note. An outline is cut at
150 lines with a note.

## Native dialogs

The folder picker (Choose a folder), the Save dialog (Export) and the open
dialog (Open licence file) do not exist headlessly. When the app asks for one,
the observation says `NATIVE DIALOG OPEN (Save): suggested "..." in "..."`.
Answer with `pick "path"` (relative paths are under `fixture/exports`), `pick`
for the suggested name and folder, or `pick-cancel`. A path outside the fixture
is refused.

## Fixture

A real tree under `DIR/fixture/home`, with `HOME`, `XDG_DATA_HOME` (so the
Trash), `XDG_CONFIG_HOME` and `XDG_CACHE_HOME` pointed into it, and
`DIR/fixture/state` for history, settings and licence. It is built twice: a
day-0 baseline is scanned and kept in history, then Pictures/Camera Roll grows
by 12 units, so Change shows `+12.0 MB since then` on Pictures.

- Home: 200 units on a 256-unit disk with 14 free, nearly full. Documents 19,
  Pictures 38 (Camera Roll 17, Holiday 2025 14, Screenshots 7), Videos 24, Music 9,
  Downloads 21, Games 22, VirtualBox VMs 20, Projects 35, .cache 6, Trash 6.
- Reclaim offers 43 units: Trash 6; node_modules of `webapp` (11, 3 months old)
  and `api-server` (6, modified today, so likely in use and not ticked); build
  output `rustlib/target` (7), `webapp/.next` (2) and `engine/build` (5, modified
  today); package and application caches `.cache/pip` and `.cache/mozilla` (3 each).
- Trash: `old-thesis-draft` (3), `holiday-raw` (2), `scratch.iso` (1).
- Licence: `--trial-days N`, `--trial-ended` or `--licensed`. The receipt key
  `LEITA-USABILITY-KEY` activates; any other is "not one the shop sold".
- Free space is the story's from the scan on, and does not change after Clean up
  until a rescan, as in the app (the story's disk is recomputed for every scan).
- File sizes differ (no two of the largest tie), 4 units at most.
- Under `run`, home is bind-mounted at `/mnt/home` in a private mount
  namespace, so the breadcrumb reads `/ > mnt > home`; `DIR/fixture/home` is a
  link to the real folder (`DIR.sys/home`). The app resolves symbolic links, so
  only a mount shortens the path. The crumbs `/` and `mnt` are still offered:
  the driver drops a scan of either with `BLOCKED:`, since the app has no way
  to be told a scan root. Export's save dialog starts in the fixture's
  Documents, as the app's own default does; relative `pick` paths are still
  under `fixture/exports`.

## Network, safety and limits

- No network. A loopback stub answers `POST /activate` and serves a signed
  release (`/release/...`); both use throwaway keys derived in `stub.odin`.
  Buy goes to `http://127.0.0.1:PORT/buy` (`LEITA_BUY_URL`) and is only reported
  (`the app asked the browser to open: ...`); no browser is opened. Requests are
  in `network.log`.
- Never outside the fixture. A command that would scan, watch, export or read a
  path outside it (a typed location, say) is dropped with `BLOCKED:`. Deletes
  and Trash act on `fixture/home`. The history, settings, licence and Trash are
  the fixture's. The driver refuses to run as root.
- Programs the app starts (`gio`, `xdg-open`, `dbus-send`, `systemctl`, `pkexec`)
  are stand-ins first on `PATH`; each logs its command line to `external.log`.
  Open, Reveal and Show in file manager report success and show nothing. The
  scheduler is a fake that records commands, so Monitoring's Scheduled scans
  switch works and installs nothing. The recorder switch asks `pkexec`, which
  refuses, and the app says so. `systemctl` answers `is-enabled` and `is-active`
  with "disabled" / "inactive", or "enabled" / "active" for `--recorder running`.
- Not reachable: native file dialogs (use `pick`), real file-manager and browser
  windows, system notifications, drag and drop from another application, the
  tray, input methods (`type` sends committed text only), and anything that needs
  more than one window. Run without `run`, the Monitoring dialog's recorder row reads
  the real machine's `/etc/systemd/system` (the app's path is a constant) and can
  differ between machines; the banner says so. `run` needs unprivileged user
  namespaces, and falls back with a warning where there are none.
- Every session is the same except the dates the app prints and the scan timings.
  The window is laid out at density 1.

## Log

`log.jsonl` has one object per step: `step`, `time` (simulated seconds), `command`,
`matched` (the control that was hit), `ok`, `error`, `frames`, `settled`,
`screenshot` (for `look`), `dialogs` and `notices`. Step 0 is the start; the last is
`done`, `give-up` or `eof`.

## An example session

```
$ printf '%s\n' 'wait 3' 'click "Menu"' 'click "Licence"' 'click "Licence to add"' \
    'type "LEITA-USABILITY-KEY"' 'key Enter' 'wait 2' 'look' 'done "activated"' |
    build/usability --out /tmp/s1 --trial-ended
[006] key: ok
  t=10.4s, 76 frame(s), settled
  dialog: Licence
  focus: button "Close"
  changed since the last step: +4 -8 (use look for everything)
    + heading L2 "Licensed to ada@example.com"
    + text "Updates released through 1 Jan 2027 are included. Pro is yours to keep in this version."
...
$ cat /tmp/s1/network.log
POST /activate -> 200
```
