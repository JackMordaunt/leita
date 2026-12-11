# Capture the current app

`tools/capture/build` builds `build/capture`, a desktop-free driver of the current
`app.Host`, scan/history/export pipeline and `view.view`. It uses jm's headless
probe and the same fonts as the window. It never substitutes canned view data.
`JM=/path/to/jm tools/capture/build` selects a dependency checkout without moving the
submodule. Build against the revision pinned by the app; record any override.

On Linux, regenerate the suite into a new output directory:

```sh
tools/capture/build
python3 tools/capture/suite.py /path/to/new-capture \
  --fixture-root /tmp/leita-example-new \
  --jm-revision "$(git -C jm rev-parse HEAD)"
```

The fixture parent must be an existing tmpfs outside protected system paths
(`/tmp` is tmpfs on the capture machine). Each output/fixture directory must be
new. The script refuses existing directories and leaves its generated files for
inspection. It never removes files, cleans Reclaim candidates, enables a
recorder, changes a licence, or reads personal history. Each host receives its
own explicit history, reports and thumbnail directory. Dependencies: Odin, jm's
native libraries, Python 3, `stat`, Git, and FFmpeg when frames are enabled.

The real fixture starts with a CMake project and 3 files. Both themes use the
same target path so its text wraps identically in Export. The generated light
fixture is archived under `light/` before dark recreates that target; no generated
files are deleted. A separate isolated
host exports its initial report. The filmed host starts a scan through Settings
→ Rescan, then the script adds an 8 MiB build object and a CMake marker and grows
a source asset from 2 to 3 MiB. A visible cue explains this external addition.
The pointer invokes Rescan, selects Change and Reclaim, then exports HTML through
the actual UI. The save-dialog path is supplied by the headless picker. It never
selects a cleanup candidate. The continuous recording includes direct pointer travel, native control
press/release feedback, reading pauses, and the saved notice.

The script checks allocated byte totals, snapshot comparison, file counts,
unread count, the new build-output classification, and the source asset's exact
1 MiB growth. A failure stops the suite. `fixture/{light,dark}/validation.json`
holds the checked numbers. JSON and HTML exports are copied into those folders;
their original destinations are generic paths alongside the generated fixture.
The fixture is generated example data, although its report accurately identifies
it as a real filesystem scan, not Leita's synthetic engine.

The hero records a running day-7 synthetic scan. In each of Sunburst,
Treemap and Icicle the pointer clicks the Users folder inside the chart, pauses
on its contents, then clicks the root breadcrumb. The scan completes at 24 s, followed by a pause on the final root view. Each navigation asserts that the
actual selected node and breadcrumb agree, and records the view, path and node.
No navigation changes the model directly. The pointer remains at the last
meaningful target during reading pauses, then takes a shallow curved route to
the next control. Travel scales with distance; hover, release and reading pauses
vary deterministically. There are no repeated parking moves or random jitter.

An optional synthetic directory-boundary clock releases the same real batches
every three video frames in both themes. The host still folds the tree and sends
its own progress/layout answers; the clock changes pacing, not entries or view
data. Its elapsed clock supplies the in-app synthetic scan counter so PNG encoding
time does not speed that counter up. Normal scans keep their wall clock. This is
a controlled demonstration, not a measurement of elapsed scan time. Every view
must show more than 10 distinct increasing progress counts while Scanning, and
all three nested visits must still be Scanning. `storyboard.json` records actions,
targets, timing, progress and navigation. Theme storyboards must match.

Videos encode original PNGs at 30 fps with libx264, the slow preset, CRF 18,
yuv420p and faststart. Encoding settings are recorded in each storyboard.

All five clean stills (Sunburst, Treemap, Icicle, Change and Reclaim) are taken
separately after the scan finishes. The Change still uses a separate day-0
comparison baseline whose generated System/Library/AssetsV2 folder is 12 GiB
larger; its day-7 scan is the ordinary synthetic disk. This gives the actual
app a sizeable blue shrink, orange growth and grey unchanged folders. The
other stills and movies keep their existing fixture. All stills have no pointer
or video cue. Use each `sunburst.png` as its theme's poster.
`--frames 60` remains accepted for compatibility: any positive value enables the
fixed 30 fps choreography; `--frames 0` skips videos. `--fixture-only` runs only
the validated filesystem scenario. Timelines are never stretched to match an
old duration; use the frame count and seconds in the manifest.

To refresh only the two Change stills without touching the movies or other
captures, build the driver and run:

```sh
python3 tools/capture/suite.py /path/to/new-compare-output \
  --compare-only --jm-revision "$(git -C jm rev-parse HEAD)"
```

The command writes `light/change.png` and `dark/change.png` at native 2560×1640,
plus `compare/{light,dark}/{before,after,validation}.json`. It uses isolated
history per theme and validates `/System` shrank, `/Users` grew and `/Library`
stayed unchanged from actual exported reports. `manifest.json` hashes every
capture and records the source and binary used.

The app lays out at 1280×820 with density 2. The driver scales the flattened
vector/glyph draws and clips at rasterisation to write 2560×1640 PNGs. It does
not upscale a 1× image. Reports are exported HTML for a browser to render at
its chosen widths/themes; this driver does not screenshot a browser.
`manifest.json` records checkout, application and capture-tool revisions, dirty
status, capture-source hashes, the declared jm revision, binary hash, geometry, sequence, validation,
and artifact hashes. Dates, scan timings, free disk space and report timestamps
remain the app's real measurements; captures are reproducible in procedure and
geometry, not byte-identical across machines or capture dates.

## Driver steps

```sh
mkdir /tmp/leita-capture-state
build/capture /path/to/generated-fixture /tmp/leita-capture-state light \
  -await Done -advance 30 -png /tmp/window.png \
  -click Treemap -advance 30 -png /tmp/treemap.png
```

The first three arguments are target, explicit isolated state directory, and
`light|dark`. It accepts jm headless steps (`-click`, `-hover`, `-key`, `-scroll`,
`-advance`, `-dump`, etc.) plus:

- `-png PATH`: current frame at 2×.
- `-await TAG`: wait up to 120 s for the real host/view to show a tag.
- `-await-heard TAG TEXT`: wait up to 120 s for the control tagged TAG to say TEXT to assistive technology, in its accessible name or description.
- `-click-top TAG`: click the last-drawn control with that tag. `-click` hits the first one, which a dialog can cover.
- `-rescan`: Ctrl+R, then wait for a newer generation to finish (Linux).
- `-pick PATH`: answer the UI's pending save/open dialog.
- `-signal PATH`, `-await-file PATH`: synchronize an external fixture mutation.
- `-frames PREFIX COUNT`: consecutive clean 30 fps PNGs named `PREFIX00000.png`, etc.
- `-movie PREFIX`, `-end-movie`: start/stop continuous frames with a macOS-style black arrow and thin white outline.
- `-chart Users`: click the Users directory in the visible chart.
- `-at PATH`: assert the selected directory and breadcrumb, then log navigation.
- `-tap TAG`: follow a shallow curve at a distance-based pace, hover, press and
  release. The action log records the exact frame count of each phase.
- `-glide X Y FRAMES`, `-hold FRAMES`: move with eased endpoints or pause.
- `-cue TEXT`: show an explicit external-action caption; an empty string clears it.
- `-stream`: use the synthetic frame clock (requires `LEITA_SYNTHETIC`).

Inside a movie, use `-tap` instead of instantaneous headless clicks. `-type`
queues text and the next `-hold` draws it. `-await TAG` asserts the expected
state at that frame; it fails rather than silently hiding extra scan time.
`-png` always omits the pointer and cue, even inside a movie.

All input dispatch and host responses are real. Theme selection is the only
view-state override. The caller owns the step list and must use generated
fixtures: ordinary app actions can write or delete files when explicitly clicked.

`-await-absent TAG` waits for a tag to disappear after an asynchronous host command.
`-absent TAG` fails when that exact tag is on the current frame. `-tags PATH`
writes every current tag, one per line. An `-await` that times out prints the
same list to standard error.

`lifecycle.py` drives this host through a local activation server and signed
release fixture (`tools/test-licence-lifecycle`). It writes light and dark PNGs,
MP4s, a contact sheet and `index.html` into a directory outside the repository.
The runs use throwaway keys. Automatic checks are off until About's checkbox is turned on. Opting in runs one signed local check and does not install a release.

`python3 tools/capture/activation.py --out /tmp/leita-activation-review` runs a
smaller first-run and activation review without videos. It captures both themes
at 1280×820 and 480×360: a fresh trial and first scan, trial over, successful
activation, malformed and unknown keys, a refunded-key refusal, an unreachable
server and HTTP 500. One further case captures the real 30-second timeout and
the pending indicator. It checks requests, persisted licence/receipt bytes,
the trial stamp, the Buy URL requested through the probe, and that Close still
works after each outcome. No browser is opened and no production endpoint is
called. The HTML index and manifest identify the native OS; a theme does not
emulate another platform.

The licence lifecycle producer also runs this matrix and retains its PNGs,
tag dumps and manifest under `build/lifecycle/captures` in each native CI job.
`-reveal TAG` scrolls an activation-dialog control into the visible body before
a click; unlike `-await`, it checks the clipped pointer hit, not just a tag.
`-expect-url URL` checks the URL the view asked the probe to open.
