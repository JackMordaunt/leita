<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="branding/hero-dark.svg">
    <img src="branding/hero-light.svg" alt="leita" width="538">
  </picture>
</p>

<p align="center"><b>leita</b> <i>(Old Norse, verb)</i> — “to search, to seek.”</p>

<h3 align="center">A disk space analyzer for Linux, Windows, and macOS.</h3>

<p align="center">Find what’s filling your disks, see what changed, and share the answer.</p>

<p align="center"><b>Free for everyone, including organisations</b> · Pro for tracking, automation and reports · source published · no telemetry</p>
<p align="center"><a href="https://mordaunt.dev/leita/">Download Leita, a disk space analyzer for Linux, Windows and macOS</a> · <a href="https://mordaunt.dev/leita/buy/">Plans and pricing</a></p>

<p align="center">
  <a href="branding/demo.mp4"><img src="branding/demo-poster.png" style="border-radius: 12px; box-shadow: 0 22px 70px rgba(0, 0, 0, 0.35), 0 0 0 1px rgba(0, 0, 0, 0.12);" alt="leita scanning a disk: the sunburst, treemap and icicle views fill in as the scan runs, in the light theme and then the dark" width="900"></a>
  <br><a href="branding/demo.mp4">▶ Watch the 38-second demo</a>
</p>

---

## Answers in seconds, not minutes

Point leita at a drive and the picture of it starts filling in at once. You
don't wait for a scan to finish: the chart grows as leita reads the disk,
and you can start exploring while the rest arrives.

- **Three ways to see it:** sunburst, treemap and icicle. Switch at any time.
- **Click to dig in:** open any folder to see what fills it.
- **Any drive or folder:** your laptop, a server, an external disk or a disk image.

Sizes are the space a file takes on disk, in the decimal units disks are sold
in: 1 GB is 1,000,000,000 bytes. On a Mac, a sparse disk image or a compressed
file is charged what it occupies, not its length.

On APFS, pure clones with the same data stream count that data once. Partially
shared clones can still make a scan's total an upper bound. Reports list local
snapshot names when macOS allows it; a refused or unsupported lookup is shown
as unknown. Purgeable bytes are unknown, and these figures do not establish
how many bytes deleting a file will return to the volume.

## Reports that make the case

Turn any scan into a file from **Export** in the settings menu. **CSV** and
**JSON** of the current scan are free. **PDF**, for the person who signs off
on a new disk, and **HTML**, to share, are Pro reports. Each lists the largest
folders and files, and how full the disk is. It lists what can be cleaned up
when you ask it to.

A CSV or JSON of the current scan, written with no licence and no earlier scan
attached, ends with: Free export of the current scan. When an earlier scan is
kept and not compared, the CSV says so. A PDF or HTML made during the 30-day
Pro evaluation, with no licence, ends with: Unlicensed copy made during the
30-day Pro evaluation.

A PDF embeds the glyphs it draws. It takes a sans font from the machine when
that font may be embedded, and otherwise Liberation Sans, which leita carries,
for Latin, Greek and Cyrillic. Other scripts come from a font on the machine,
so a PDF is not refused for want of a font.

## See what changed

leita keeps the 30 newest scans of each place. A scan stores an entry only
when it holds at least 1 MiB. Scan the same place again with `--compare`, once
an earlier scan of it can be read, and leita shows what grew and what shrank
among the entries it kept. A scan on its own keeps this one and does not
compare. `--compare` with nothing earlier to read does not start the evaluation.

A place read before is read again only where it changed. leita keeps the whole
tree of that place beside the scans, and asks the system what changed since:
the change journal on macOS and Windows, each folder's modification time on
Linux. When the system cannot say, or too much has happened since, leita reads
the place whole and tells you why. A file written in place, in a folder the
update does not read again, is measured again on macOS and Linux: one of 1 MiB
or more at every scan, a smaller one within 8 scans. On Windows a file held
open across scans can keep its old size until the next whole read.
On Linux a place last read whole over 7 days ago is read whole the next time.
`leita --whole` reads everything again. `--no-history` neither uses that tree
nor keeps the scan.

A tree no scan has rewritten in 30 days is deleted. The next scan of that
place reads it whole.

Linux keeps no record of what changed while nothing was listening, so there
leita asks each folder when it last changed. `sudo leita journal on`, or
Record changes as they happen in the window's Monitoring, installs a recorder:
the system service leita-journal, running a root-owned copy of leita, with only
the two capabilities fanotify needs. From the release archive that copy is
`/usr/local/libexec/leita/leita`. A `.deb` or `.rpm` installs its own at
`/usr/libexec/leita/leita`, and `leita journal on` only enables the service.
The recorder is off until you turn it on. `leita journal off` stops it and
removes its logs, and removes the service too unless a package installed it.
The logs, one file a filesystem in `/var/lib/leita/journal`, hold a hash of
each changed folder's path and when it changed, never the name, and drop what
is older than 30 days. `leita journal status` says which filesystems are
recorded. btrfs subvolumes are not recorded yet, and a scan there asks each
folder as before. A scan on Linux says which it used: "(recorded changes)" or
"(folder times)".

In the window, and on the command line, a scan is kept either way, and so is
the log of what leita deleted. Comparing that scan with an earlier one,
scheduling a scan, or writing a PDF or HTML report is Pro. The 30-day
evaluation starts the first time one of those can be carried out. A comparison,
including Change in the window, starts it only when an earlier scan of that
place can be read. It does not start when you open leita, scan, or choose
Change with nothing earlier that can be read. Once it has ended, comparison
needs a licence; the snapshots stay.

## Scheduled scans

Have leita scan the places you care about every hour, day or week while it is
closed, so change tracking has a steady record. Open **Monitoring** (in the
settings menu, the gear in the toolbar), add a place, and turn on **Scheduled
scans**. Each scan runs gently, at low priority, and is kept like any other
scan.

leita keeps nothing running: it hands one hourly entry to your system's own
scheduler (a systemd user timer on Linux, a Task Scheduler task on Windows, a
launchd agent on macOS), which starts `leita monitor run`, scans whatever is
due and exits. Turning monitoring off removes that entry; nothing runs unless
you turn it on. The same is there from the terminal:

```sh
leita monitor add ~/Projects --every daily
leita monitor on
leita monitor list
leita monitor off
```

Each watched place can raise an alert: when its disk passes a percent used or
falls under a free space you set, when it is forecast to fill within some
days, from the scans kept so far, or when the place grows far faster than it
has been. An alert shows once, as a desktop notification and in Monitoring,
the scan it first appears, and again only after it has cleared:

```sh
leita monitor add D: --warn-used 80 --fail-used 95 --min-free 20GB --full-within 14 --growth
```

To hear of alerts on your own server, add a webhook in Monitoring, or from the
terminal. Each new alert is posted as JSON, over https, with a summary of the
scan in the report schema ([report/SCHEMA.md](report/SCHEMA.md)); the folder
paths inside a place stay out unless you pass `--paths`. A delivery the server
cannot take waits and is tried again, with backoff, on later runs.

```sh
leita monitor webhook add https://hooks.example.com/leita
leita monitor webhook test
```

Each request carries `X-Leita-Timestamp`, the Unix seconds it was signed at,
and `X-Leita-Signature`: `sha256=` and the hex HMAC-SHA256 of the timestamp, a
full stop and the body, keyed with the secret `webhook add` prints. A server
checks it like this, and refuses a timestamp far from now:

```python
import hmac, hashlib
expected = "sha256=" + hmac.new(secret.encode(), f"{timestamp}.{body}".encode(), hashlib.sha256).hexdigest()
ok = hmac.compare_digest(expected, signature)
```

The body's members are described in [webhook/event.odin](webhook/event.odin).

Scheduled scans, their alerts and webhooks need Pro, with the same 30-day
evaluation. Turning them off, and removing a place or a webhook, does not.

For an existing Prometheus node_exporter textfile collector, opt in with
`leita monitor metrics /path/to/textfile/leita.prom`. Scheduled runs then
write bounded scan and volume gauges, with measurement timestamps and
explicit partial/estimated-accounting indicators. `leita monitor metrics off`
stops writing. The [metrics guide and sample Grafana dashboard](tools/metrics/README.txt)
explain permissions, path labels, limits and freshness checks.

## Free up space, safely

Reclaim lists a folder only when a rule proves what it is and that it will be
made again: build output, installed dependencies, Python caches and
environments, downloaded packages, application caches it knows by name, and
the Trash. On a Mac that list also has Xcode's DerivedData and device support,
the simulator's cache at `Library/Developer/CoreSimulator/Caches`, Chrome's
cache, caches under `Library/Caches` that are on its list, and your Trash on
another volume, at `/Volumes/<name>/.Trashes/<your numeric user id>`.
Nothing under a system directory is listed, and nothing inside `.git`.

Time Machine, iPhone backups, Xcode archives, the simulators' disks, and
Docker's or OrbStack's virtual disk are not rules. A folder inside them is
listed only when a rule matches it.

Each item shows its charged size and why it is safe to delete. That size is not always what deletion frees.

Each deletion leita makes is recorded: the path, how big it was, when, and
whether it failed. Scans older than the newest 30 are forgotten. This record
is kept. Read it in the window under Activity in the settings menu, or with
`leita history`, newest first; `--since DATE` and a folder narrow it and `--json`
writes it for a program.

## Private by design

- **No telemetry.** leita sends nothing about you or your disks, and nothing
  anywhere unless you tell it where. It reaches the network only in these cases.
  Adding a licence key in the window, or with `leita licence activate KEY`,
  sends one POST to `https://mordaunt.dev/leita/activate`; the body holds the
  key and nothing else. When a licence kept on this machine no longer verifies, and the key
  from the receipt was kept beside it, leita sends that key once more, to the
  same address. Choosing **Refresh licence** also sends the saved key once to
  that address, to fetch renewed update coverage. A failed refresh leaves an
  existing valid licence and its Pro rights unchanged; the app reports the
  failure. If a stored line no longer verifies, it stays on disk when recovery fails.
  Manual checks in Settings → Updates and `leita update --check`, plus automatic checks
  if you enable them, read the latest release on GitHub,
  `releases/latest/download`: a GET for
  `sha256sums.txt`, its signature, `version.txt`, `released.txt` and, if you
  ask for the update, the new program. A signature that does not verify is
  not installed. These requests carry the User-Agent `leita/<version>` and
  nothing from your machine. **Open licence file** and `leita licence add`
  verify and keep a licence you already have, without a network request.
  Last, each webhook you add receives the alerts you chose it
  for, and a test when you ask, at the address you gave and nowhere else. The
  source is published, so you can check.
- **No account.** Linux builds carry SDL3 and their C++ runtime. libcurl
  is opened only for that POST, for webhooks and for update checks and
  downloads, and leita runs without it. Windows's zip carries `SDL3.dll`
  and `accesskit.dll` beside the window. Platform support, below, is where
  glibc and OS versions are stated, and those rows are not a support claim.
- **Your data stays with you.** Scans, settings and the deletion record stay
  on your machine. A webhook carries the folder paths inside a place only if
  you allow it.

## Platform support

**Supported** means the release gate has accepted that system for the
behaviour named. No row is supported. **Tested** means a candidate run of a
named commit did the behaviour in that row. **Best-effort** means the
environment is unverified and carries no compatibility guarantee. No release
is published, and a continuous-integration candidate is not a published
supported release. A newer system does not stand in for an older one. A
glibc symbol is not a runtime floor. Naming a system does not mean its vendor
still maintains it, and it is not an endorsement to keep using it.

| Piece | Highest glibc symbol | Configured ABI | Oldest executed | Tier |
| --- | --- | --- | --- | --- |
| Linux command line, x86_64 | `GLIBC_2.14` on dry run `d8187045`. Not a runtime floor. | link setting 2.17 | CentOS 7.9 VM, glibc 2.17, kernel 3.10.0-1160.80.1.el7.x86_64, commit `08a0ab71`: scan and reports. One walk test failed. | tested candidate |
| Linux command line, arm64 | `GLIBC_2.17` on the same dry run. Not a runtime floor. | link setting 2.17 | glibc 2.26 userspace, host kernel 7.2.5, dirty `13201ab9`: hard links, a mount boundary, and cancellation. Not a native arm64 machine, and not an old kernel. | tested candidate |
| Linux window, x86_64 and arm64 | `GLIBC_2.34` on the same dry run. Not a runtime floor. | build setting 2.35, ceiling 2.34 | Dirty `13201ab9` printed terminal fixture output on Ubuntu 22.04 (glibc 2.35) and Debian 12 (2.36); the scan exit status was not recorded. A separate 2.31 build printed fixture output on Ubuntu 20.04 and Debian 11. Kernel not recorded. arm64 was not a native arm64 machine. | tested candidate |
| Windows x64 | pending | pending | native floor validation not yet verified | best-effort |
| Native Windows ARM64 | unavailable | unavailable | no binary | unavailable, not supported |
| Windows x64 on ARM | pending | pending | native floor validation not yet verified | best-effort |
| macOS, arm64 and x86_64 | pending | deployment target 11.0 | native floor validation not yet verified | best-effort |

These observations are from the named commits and do not certify current HEAD. The symbol column is [dry run 39844489678](https://github.com/JackMordaunt/leita/actions/runs/39844489678) at `d8187045`: not a runtime floor, and not a published supported release. That window did not load a shared libstdc++. The `13201ab9` runs are a dirty tree. Their arm64 userspace is not a native arm64 machine, and the recorded kernel there is the host's. The local window stay-up does not cover the continuous-integration SDL build. The [test suite](https://github.com/JackMordaunt/leita/actions/runs/39949781383) at `8131fec8` passed on hosted `ubuntu-latest`, `macos-latest`, and `windows-latest`. Those images are not Windows 10, Windows 11, or macOS 11 floor validation.

**Accessibility.** Whether a screen reader speaks Leita's stories is unverified. A linked library, an accessibility tree, or a snapshot is not speech.

## Get started

Open **Leita** and pick a drive or folder. On Windows, running as an
administrator lets a scan of an NTFS volume read the Master File Table, which
is faster. Without that, leita walks the volume.

**Linux.** Release builds use glibc, on `amd64` and `arm64`. The command
line is built against glibc 2.17 and the window against 2.35. The
[ABI gate](tools/abi-gate/floors.conf) limits their required GLIBC symbols
to 2.17 and 2.34 respectively. SDL3 and the C++ runtime are included;
libcurl is optional and is needed for activation, webhooks and updates.
A musl-only system, such as an unmodified Alpine installation, cannot run
these glibc binaries.

These build limits do not establish runtime support on every distribution
or kernel. The amd64 command line has run on a CentOS 7.9 guest with glibc
2.17 and Linux 3.10; the arm64 command line has not been validated on a
2.17 userspace. Platform support above records the measured revisions
and their limitations. Linux candidate validation includes Ubuntu 22.04 and
Debian 12 userspaces. The window built at the current release floor has
no runtime validation below glibc 2.35, and linking AccessKit does not
establish spoken screen-reader behavior. The [release dry run](https://github.com/JackMordaunt/leita/actions/runs/39844489678)
records the Linux builds and enforced ABI checks; it published no release.
Compatibility does not establish that a distribution still receives
security updates.

`<version>` below is the tag, such as `v1.2.0`. `<arch>` is `amd64` or
`arm64`.

- `leita-<version>-linux-<arch>.tar.zst` holds `leita`, the window `Leita` in
  `app/`, `LICENSE.md` and `THIRD_PARTY.md`.
- `leita-<version>-linux-<arch>.AppImage` is the window as one file.
- `leita-<version>-linux-<arch>.deb` and `.rpm` install `leita` and `Leita` on
  `PATH`, the desktop entry, and the recorder's unit. The short name `le` is
  what `just install` adds. The packages leave it out, because a Debian
  package named `le` already owns `/usr/bin/le`.

**macOS.** The measured binaries record a minimum OS version of 11.0. That
record is not native floor validation, which is not yet verified on macOS 11,
on Intel or on Apple silicon. Open
`leita-<version>-darwin-universal.dmg` from a published release and drag
**Leita** onto **Applications**, then open it from Applications. No published
signed and notarised release is verified here. Check the status of the actual
download. macOS may ask before
Leita reads your Desktop, Documents, Downloads or another disk. To scan
everything, give Leita **Full Disk Access** under Privacy & Security, in
System Settings (System Preferences before macOS 13).

**Windows.** Native Windows ARM64 is unavailable, not supported. From a
published release, run `leita-<version>-windows-amd64-setup.exe`: it installs
to Program Files with a Start menu entry, and can add `leita.exe` to `PATH`.
Or open `leita-<version>-windows-amd64.zip`, which holds `leita.exe`, and in
`app/` the window `Leita.exe` with `SDL3.dll` and `accesskit.dll` beside it.
A continuous-integration candidate is not a published supported release.
Native floor validation for Windows 10, Windows 11, and an x64 binary on ARM
is not yet verified.

Prefer the terminal? `leita` does the same, and writes reports too, under a
licence. `just install` also puts it on `PATH` as `le`:

```sh
leita D: --report usage.pdf
```

`leita -h` lists every option. On a Mac, the command comes inside the app,
at `Leita.app/Contents/Helpers/leita`; link it onto your PATH once:

```sh
sudo mkdir -p /usr/local/bin && sudo ln -sf /Applications/Leita.app/Contents/Helpers/leita /usr/local/bin/leita
```

The window is `Leita.app/Contents/MacOS/Leita`, and it takes the same
arguments: `/Applications/Leita.app/Contents/MacOS/Leita ~ --report usage.pdf`.

## Updating

Leita never installs an update automatically. Automatic checks are off by
default. Enable Auto in Settings → Updates to check once when the window opens and once
a day while it stays open. A notice offers the release notes and an explicit
Update or Download action; dismissing it hides that version. Turning checks
off stops future scheduled checks. No scan or disk data is sent.

You can always check manually in Settings → Updates or run
`leita update --check`: it prints this version and the latest release's, and
exits 0 when they match, 2 when a newer one is out and 1 when it could not
ask or the release signature did not verify. `leita update` downloads the new
build of the program you ran (a patch from your build when the release has
one), requires the signature of `sha256sums.txt` to verify, checks the
download against the sha256 that file names, and replaces the program; run it
again to use the new one. The updater locks the installation, keeps the old
program beside it as `leita.old` (`leita.exe.old` on Windows), and replaces
the executable in one filesystem operation. An empty `<program>.update.lock`
stays beside it so later updates lock the same file. An interruption before
replacement leaves the installed program in place. In the window, Settings → Updates has Check now; a
newer release is offered as Update, which replaces the window the same way,
or as Download, the release page, for a copy that is not replaced in place.

A copy that is still Pro is replaced only when the release's `released.txt`
verifies and its instant is at or before the licence's paid-through date. A
later release, or one with no authenticated instant, is left uninstalled.

A copy a package manager, Scoop, an AppImage or the Windows installer put
there, and a copy inside `Leita.app`, is not replaced in place: `leita update`
says where to download the new release instead. The Linux recorder's own
binary is not replaced either, and a running recorder is left as it is; after
you update the copy you run, `sudo leita journal on` installs that copy and
restarts the recorder. A macOS app is sealed by its signature, so it is
replaced whole, by the new disk image. On Linux the update needs libcurl,
which most desktops have. On Windows, replacement requires filesystem support
for replacing an open executable in place; otherwise Leita leaves the installed
program unchanged and offers the release page.

## Where leita keeps things

Scans, settings and the licence stay in one folder on this machine.

- **Linux:** `$XDG_DATA_HOME/leita` when that variable is an absolute path,
  otherwise `~/.local/share/leita`.
- **macOS:** `~/Library/Application Support/leita`.
- **Windows:** `%LOCALAPPDATA%\leita`.

The folder holds `history.db` (the scans and the deletion record),
`baselines/` (the tree of each place, replaced on each scan), `settings.db`
(the language, the theme and the watches), `licence`, `first-use` (when the
trial began), `trial-seen` (the latest clock the trial was read at, so a clock
set back does not reopen it) and `monitor.lock`.

Handing the watched places to another operator is described in [Handover](docs/handover.md).

The recorder's logs on Linux are `/var/lib/leita/journal`. Monitoring's
scheduler entry is separate: `leita-monitor.service` and `leita-monitor.timer`
under `$XDG_CONFIG_HOME/systemd/user`, or `~/.config/systemd/user` when that
variable is unset or not absolute; the Task Scheduler task `leita\monitor` on
Windows; and `~/Library/LaunchAgents/dev.mordaunt.leita.monitor.plist` on
macOS, with its output in `~/Library/Logs/leita/monitor.log`.

Thumbnails are `leita/thumbnails` under the user cache directory:
`~/.cache` on Linux, or `$XDG_CACHE_HOME` when that is set; `~/Library/Caches`
on macOS; the local application data folder on Windows. One unused for 30 days
is removed, and the folder is kept within 256 MiB.

## Language and theme

The window opens in the light theme. The settings menu switches it to the dark
theme, and the choice is kept.

The language is the first leita offers from LANGUAGE, then from the first of
LC_ALL, LC_MESSAGES and LANG that is set. On Windows it also tries the user's
locale. With none of those, it is English. On a Mac, a window started without
them opens in English. The settings menu can set it to English, Spanish,
Portuguese (Brazil), French, German, Italian, Russian, Japanese, Chinese
(Simplified) or Korean.

## Scripts and monitoring

Alert from your RMM tool the moment a drive passes 90% used, without writing a
report. `--warn-used` and `--fail-used` check the percent used,
`--min-free` checks the bytes still free, and leita exits with a code your
script or RMM tool (NinjaOne, Datto, ConnectWise, ...) can act on:

```sh
leita D: --warn-used 80 --fail-used 95 --min-free 20GB
```

| Exit code | Meaning |
| --- | --- |
| 0 | No limit was crossed |
| 1 | A bad flag, a target that could not be scanned, or another error |
| 2 | A `--warn-used` limit was crossed |
| 3 | A `--fail-used` or `--min-free` limit was crossed |

The [RMM recipes](tools/rmm/USAGE.txt) wrap this scan contract for Bash and
PowerShell, with fixture-tested exit handling, JSON validation and a timeout.

`leita monitor run` exits 0 when monitoring is off, or when another run holds
the lock and this one stands aside. It exits 1 when a place could not be
scanned or kept, or the command could not do what it was asked. Its codes are
0 and 1. `leita journal` and `leita licence` exit 0 when done and 1 when not.

A one-line summary goes to standard error (`warn: 83.4% used, at or past
--warn-used 80%`); nothing is printed for an OK scan beyond the usual summary.
Add `--report - --format json` to also get the full scan on standard output,
with the verdict in its `thresholds` member (`report/SCHEMA.md`). What leita
prints is plain text in a pipe, a log or an agent's hands; only a person at a
terminal sees it styled, and `--color never` or `LEITA_COLOR=never` keeps it
plain there too.

## Licensing

**Scanning, charts, search, safe cleanup, the deletion log, and a CSV or JSON
of the current scan are free for everyone**, including an organisation.

**Pro** compares scans and growth, runs scheduled scans and their alerts, and
writes PDF and HTML reports. It works for 30 days from the first time you
compare a scan with an earlier one that can be read, schedule one, or write a
PDF or HTML report, so you can try it. Opening leita, scanning, and `--compare`
with nothing earlier to read do not start that clock. The evaluation is not a
paid year of updates.

A paid licence is Pro or Organisation, and each unlocks the same Pro features. They
differ in who may use them:

| Licence | A year | Who |
| --- | ---: | --- |
| Pro | $39 | One person, including commercial use and work on client machines |
| Organisation | $499 | One organisation, internal use at all its locations |

A paid year includes the versions released during it. Pro is yours to keep in
those versions after the year ends. For a subscription, cancelling renewal
stops the next charge; it does not remove Pro from covered versions. A later
version runs as Free until another year is paid. A licence you already have
keeps the rights it was sold with, and it does not expire.

Without the window, `leita licence activate KEY` exchanges the shop key from
your receipt for a licence and keeps the verified line and receipt key beside
leita's data. It sends only the key to the same activation address as the window,
waits at most 30 seconds, and follows no redirects. An unavailable server, a
rejected or refunded key, or an invalid response leaves the existing licence
alone and exits 1. `LEITA_ACTIVATE_URL` replaces the address for sandbox testing,
for example `https://mordaunt.dev/leita/sandbox/activate`.

`leita licence add FILE` keeps a licence file you already have from your
receipt (or the line in it beginning `leita.`), without a network request.
The file can be a raw signed line or a downloaded receipt containing exactly
one signed line. The app verifies that line locally and ignores the receipt's
headers and key. An invalid or ambiguous file leaves the existing licence alone.
`leita licence` shows whose it is, its tier and the paid-through date. A line
keeps Pro for a release made at or before that date, and a later release runs
Free. With no licence, it says whether the Pro evaluation has started and how
long it has left.
`leita licence remove` forgets the one
kept here. For a single run, as in a container, set `LEITA_LICENCE` to that
line instead.

To add a licence, choose **Licence** in the settings menu, paste the licence
key from your receipt, and choose **Add licence**. Or choose **Open licence
file** to import the download offline.

If you activated with a receipt key, choose **Refresh licence** after renewing
to fetch the new update coverage without retyping the key. Refresh never
replaces an existing valid licence with less update coverage. An offline file
import does not keep the receipt key: import an updated download after renewal,
or activate with the key to enable **Refresh licence**.
The terms are in [LICENSE.md](LICENSE.md).

## Build from source

The executable entrypoints are `cmd/cli` and `cmd/gui`. Package `cli` owns
argument parsing and maps commands to domain operations. The window calls typed
domain operations through `gui/app`; `cmd/gui` first routes terminal invocations
to the same `cli` package. The development hot reload executables live in
`cmd/gui-host` and `cmd/gui-child`.

leita is written in [Odin](https://odin-lang.org) and builds with
[just](https://just.systems). `just deps` fetches the jm submodule and builds
the libraries both binaries link. On macOS and Linux that includes SDL3, built
with cmake, and the window then needs no SDL3 installed. A Mac needs nothing
from Homebrew to run it.

```sh
just run             # -debug -o:minimal, no sanitizer, on the home directory
just run speed       # -debug -o:speed, the debug allocator still on
just run asan        # -debug -o:none -sanitize:address
just run tsan        # -debug -o:none -sanitize:thread
just run release     # the candidate, licence and update keys required
just build           # the same modes, without opening the window
just hot             # the minimal window, the view reloaded on every edit
just publish         # release only, then this OS's packages (none on Windows yet)
just install         # the release command line on PATH, as leita and as le
just test
```

`just` alone lists every recipe.

## FreeBSD command line

The FreeBSD amd64 command line was validated on FreeBSD 15.1-RELEASE-p3.
The [native validation run](https://github.com/JackMordaunt/leita/actions/runs/41454512558),
for source revision `a50c63a`, covers UFS, ZFS with lz4 compression, and nullfs
mount boundaries. It checks sparse and hard-linked files, unread folders,
whole scans, CSV/JSON reports, saved history, threshold exit codes and repeated
monitor runs. Native C, Python and Odin stat probes also verify the file metadata
layout and allocated-byte measurements.

This is CLI support. The window is a separate follow-up. FreeBSD has no
published release or updater artifact. The development candidate is available
in the run's `freebsd-15.1-amd64-cli-candidate` Actions artifact, rather than
GitHub Releases. As root, install its runtime dependency with `pkg install curl`.
Then, as your normal user, from the directory containing the candidate tarball:

```sh
tar -xzf leita-freebsd-ci-freebsd-amd64.tar.gz
./leita-freebsd-ci-freebsd-amd64/bin/leita /path/to/scan
```

The archive carries install instructions, licence notices and `BUILD.json`
with the source revision, compiler and dynamic-library requirements. It uses
the system's libcurl and does not bundle FreeBSD system libraries.

To check the FreeBSD source selection from Linux or macOS:

```sh
just check-freebsd
```

For a native build, use a fresh checkout with the jm submodule and install
`bash`, `curl`, `git`, `just` and `python3` from FreeBSD packages. The base
system supplies `cc` and `ar`. Build Odin from the same pin as
[the CI setup](.github/actions/setup/action.yml), using the supported LLVM
version, following [Odin's source-build instructions](https://odin-lang.org/docs/install/).
[FreeBSD CI](.github/workflows/freebsd.yml) records the precise setup for a
15.1 amd64 VM. Then, as your normal user:

```sh
just freebsd-build           # CLI only; rebuilds SQLite, zstd and the mount shim
just freebsd-test            # native stat diagnostic, imported tests and scan/report check
just freebsd-package speed  # development archive, dependency metadata and notices
```

The binary is `build/speed/leita`; archives are written under `build/package/`.
`just freebsd-package` uses release mode and requires the same
`LEITA_LICENCE_KEY` and `LEITA_UPDATE_KEY` public keys as other platforms.
It does not publish anything.

FreeBSD reads each place whole; incremental reuse and a native change
recorder are unavailable. Schedule `leita monitor run` externally with cron.
File allocation is measured from the filesystem's allocated blocks. ZFS data
sharing can make summed file allocations an upper bound on unique file data.
File totals, dataset/pool usage, snapshot usage and bytes freed by deletion
are different quantities; reclaimable bytes remain unknown. Jails that hide
mount identities cannot currently be scanned; visible mount metadata is
required.

## Agents

The [agent and operator guide](docs/agent-cli.md) is the current scan and JSON contract. The [evaluation record](docs/evaluation.md) is the measured cost and correctness evidence. Local checks live in [eval/card594](eval/card594/README.md).
