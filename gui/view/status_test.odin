package leita_view

import "core:strings"
import "core:fmt"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../query"

// The status strip in a probe, the host's progress made up by hand.

@(private = "file")
Status_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
status_open :: proc(s: ^Status_Rig) {
	model_init(&s.m, "/top")
	s.m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&s.h, view, &s.m, {1000, 700}, fonts)
}

@(private = "file")
status_close :: proc(s: ^Status_Rig) {
	render.headless_destroy(&s.h)
	model_destroy(&s.m)
}

// deliver delivers prog as the scan's progress and runs frames until it has
// laid out: a row lays out what it holds by the sizes they had the frame before.
@(private = "file")
deliver :: proc(s: ^Status_Rig, prog: query.Progress_Result) {
	ui.probe_deliver(&s.h.p, query.Progress{}, prog)
	ui.probe_advance(&s.h.p, 3, 1.0 / 60)
}

// The chart's switch is as far down the window whatever the status says: a scan
// with nothing to say, one finished with how it read its place, one refused a
// folder mid-scan, and one with two warnings at once.
@(test)
the_chart_holds_still_as_the_status_changes :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	base := query.Progress_Result{generation = 1, target = "/top", nodes = 10, bytes = 1024}

	scanning := base
	scanning.state = .Scanning
	deliver(&s, scanning)
	was := ui.probe_bounds(p, "Sunburst")
	testing.expect(t, was.h > 0, "the chart's switch is drawn")

	updated := base
	updated.state = .Done
	updated.kept, updated.updated, updated.reread, updated.since = true, true, 3, 1_700_000_000
	deliver(&s, updated)
	// The item count remains visible as the scan state changes.
	_, counted := last_tag(p, "10 items")
	testing.expect(t, counted, "the counters are drawn")
	testing.expect(t, !ui.probe_tagged(p, "\u00A0· read again where changed"), "how the scan read is not a fragment")
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), was)

	refused := scanning
	refused.unread = 3
	deliver(&s, refused)
	testing.expect(t, ui.probe_tagged(p, "3 folders could not be read."), "the refused folders are counted")
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), was)

	both := updated
	both.updated, both.why = false, "too much has happened on the volume"
	both.unread, both.slow = 2, true
	deliver(&s, both)
	testing.expect(t, ui.probe_tagged(p, "2 folders could not be read."), "the most pressing message shows")
	testing.expect(t, !ui.probe_tagged(p, "+1 more"), "additional issues stay behind the warning icon")
	warning := ui.probe_bounds(p, "2 folders could not be read.")
	ui.probe_move(p, warning.x + warning.w / 2, warning.y + warning.h / 2)
	ui.probe_advance(p, 40, 1.0 / 60)
	testing.expectf(t, ui.probe_tagged(p, strings.concatenate({"2 folders could not be read.\n", tr(.Slow_Hint)}, context.temp_allocator)), "names: %v", ui.probe_names(p))
	testing.expect(t, !ui.probe_tagged(p, "\u00A0· read whole"), "a whole read is not a fragment")
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), was)

	deliver(&s, scanning)
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), was)
}

// A failed scan's banner stands where the chart was, not above it.
@(test)
a_failed_scan_shows_its_banner_in_the_charts_place :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	deliver(&s, {generation = 1, state = .Scanning, target = "/top"})
	testing.expect(t, ui.probe_bounds(p, "Sunburst").h > 0, "the chart's switch is drawn")
	deliver(&s, {generation = 1, state = .Failed, target = "/top", problem = "no such directory"})
	testing.expect(t, ui.probe_tagged(p, "no such directory"), "the banner says why")
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst").h, 0)
}

// partial_rings is /top with two folders, docs and cache, the second left short
// by the walk, as the host answers for a tree that did not finish.
@(private = "file")
partial_rings :: proc(incomplete: bool) -> query.Rings_Result {
	arcs := make([]query.Arc, 2, context.temp_allocator)
	arcs[0] = {
		node      = 2,
		name      = "docs",
		bytes     = 60,
		directory = true,
		depth     = 1,
		sweep     = 0.6,
		up        = -1,
		was       = -1,
	}
	arcs[1] = {
		node       = 3,
		name       = "cache",
		bytes      = 40,
		directory  = true,
		depth      = 1,
		start      = 0.6,
		sweep      = 0.4,
		up         = -1,
		was        = -1,
		incomplete = true,
	}
	crumbs := make([]query.Crumb, 1, context.temp_allocator)
	crumbs[0] = {1, "/top"}
	return {
		generation = 1,
		dir = 1,
		crumbs = crumbs,
		bytes = 100,
		was = -1,
		arcs = arcs,
		incomplete = incomplete,
	}
}

@(private = "file")
deliver_rings :: proc(s: ^Status_Rig, r: query.Rings_Result) {
	ui.probe_deliver(&s.h.p, query.Rings{generation = 1, dir = query.ROOT}, r)
	ui.probe_advance(&s.h.p, 60, 1.0 / 60)
}

// A scan that failed after it read something keeps the chart it grew, and says
// why in the status instead of a banner in the chart's place.
@(test)
a_failed_scan_that_grew_keeps_its_chart :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	deliver(
		&s,
		{
			generation = 1,
			state = .Failed,
			target = "/top",
			problem = "out of memory",
			nodes = 40,
			bytes = 100,
		},
	)
	deliver_rings(&s, partial_rings(true))
	testing.expect(t, ui.probe_bounds(p, "Sunburst").h > 0, "the chart's switch is drawn")
	testing.expect(t, ui.probe_bounds(p, "Sunburst chart").w > 0, "and the chart")
	testing.expect(
		t,
		ui.probe_tagged(p, "The scan failed, so the chart is incomplete: out of memory"),
		"the status says why",
	)
	testing.expect(t, !ui.probe_tagged(p, "The scan failed"), "and no banner stands in its place")
}

// A stopped scan's chart is marked as short: the hub, and the directory the walk
// left, are outlined and tagged; one that finished carries none; and the chart's
// tree and the status say so.
@(test)
a_stopped_scans_chart_is_marked_incomplete :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p

	deliver(&s, {generation = 1, state = .Stopped, target = "/top", nodes = 40, bytes = 100})
	deliver_rings(&s, partial_rings(true))
	testing.expect(t, ui.probe_tagged(p, "incomplete cache"), "the folder the walk left")
	testing.expect(t, ui.probe_tagged(p, "incomplete top"), "the hub")
	testing.expect(t, !ui.probe_tagged(p, "incomplete docs"), "and not the one it read")
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(
		t,
		strings.contains(said, `tree item "cache, 40 B, 40.0% of top, incomplete"`),
		said,
	)
	testing.expect(t, strings.contains(said, "of top, 100 B, 2 items, incomplete"), said)
	testing.expect(
		t,
		ui.probe_tagged(
			p,
			"The scan was stopped, so the chart is incomplete. Outlined folders were not read in full.",
		),
		"the status says so",
	)

	s.m.mode = .Treemap
	ui.probe_advance(p, 60, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "incomplete cache"), "the folder's box")
	testing.expect(t, ui.probe_tagged(p, "incomplete top"), "and the frame")

	// A finished scan with nothing short has no mark.
	deliver(&s, {generation = 1, state = .Done, target = "/top", nodes = 40, bytes = 100})
	clean := partial_rings(false)
	clean.arcs[1].incomplete = false
	deliver_rings(&s, clean)
	testing.expect(t, !ui.probe_tagged(p, "incomplete cache"), "nothing is outlined")
	testing.expect(t, !ui.probe_tagged(p, "incomplete top"), "the frame is not")
}

// A full data volume is a persistent storage problem, not a failed scan or
// an action toast. It is visible before the first scan and survives actions.
@(test)
a_storage_warning_survives_scans_and_action_notices :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	warning := "Settings: storage is full; existing values can be read."
	deliver(&s, {storage_problem = warning})
	testing.expect(t, ui.probe_tagged(p, "Settings or history cannot be saved"))
	testing.expect(t, ui.probe_tagged(p, warning))
	deliver(&s, {generation = 1, state = .Done, target = "/top", storage_problem = warning, notice = {id = 1, text = "Another action finished"}})
	testing.expect(t, ui.probe_tagged(p, warning), "an action does not hide the storage problem")
	testing.expect(t, ui.probe_tagged(p, "Done"), "the scan still completes")
	deliver(&s, {generation = 1, state = .Done, target = "/top"})
	testing.expect(t, !ui.probe_tagged(p, "Settings or history cannot be saved"), "the warning clears when persistence recovers")
}

// Storage and update notices float over a populated chart without moving it.
@(test)
floating_notices_leave_the_chart_in_place :: proc(t: ^testing.T) {
	for size in ([]ops.Size{{1000, 700}, {480, 360}}) {
		s: Status_Rig
		status_open(&s)
		p := &s.h.p
		p.size = size
		base := query.Progress_Result{generation = 1, state = .Done, target = "/top", nodes = 3, bytes = 100}
		deliver(&s, base)
		deliver_rings(&s, partial_rings(false))
		chart := ui.probe_bounds(p, "Sunburst chart")
		testing.expect(t, chart.w > 0)
		base.storage_problem = "disk full"
		ui.probe_deliver(p, query.Update{}, query.Update_Result{notice = true, latest = "9.9.9", page = "https://example.com"})
		deliver(&s, base)
		testing.expect_value(t, ui.probe_bounds(p, "Sunburst chart"), chart)
		dismiss := ui.probe_bounds(p, "Dismiss banner")
		testing.expectf(t, dismiss.w > 0 && dismiss.x + dismiss.w <= size.x && dismiss.y + dismiss.h <= size.y, "storage dismiss inside %v: %v", size, dismiss)
		testing.expect(t, ui.probe_click(p, "Next message"))
		ui.probe_advance(p, 4, 1.0 / 60)
		testing.expect_value(t, ui.probe_bounds(p, "Sunburst chart"), chart)
		for name in ([]string{"Download the update", "Release notes", "Dismiss banner"}) {
			b := ui.probe_bounds(p, name)
			testing.expectf(t, b.w > 0 && b.x + b.w <= size.x && b.y + b.h <= size.y, "%s inside %v: %v", name, size, b)
		}
		status_close(&s)
	}
}

@(test)
status_warning_dialog_lists_current_messages :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	p.size = {480, 360}
	prog := query.Progress_Result{generation = 1, state = .Failed, target = "/top", nodes = 40, problem = "out of memory", unread = 2, slow = true}
	deliver(&s, prog)
	chart := ui.probe_bounds(p, "Sunburst")
	name := "The scan failed, so the chart is incomplete: out of memory"
	testing.expect(t, ui.probe_click(p, name))
	ui.probe_advance(p, 5, 1.0/60)
	testing.expect(t, s.m.status_open)
	// In the smallest window the scan's own messages are one line, the first
	// and a mark that more follow, and the count is left to the title.
	more := strings.concatenate({name, " …"}, context.temp_allocator)
	for text in ([]string{tr(.Status_Warnings), "2", more}) {
		testing.expectf(t, ui.probe_tagged(p, text), "missing %s", text)
	}
	testing.expect(t, !ui.probe_tagged(p, "2 folders could not be read."), "the count is in the title")
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), chart)
	prog.unread, prog.slow = 0, false
	deliver(&s, prog)
	testing.expect(t, !ui.probe_tagged(p, more), "the flash follows progress")
	_, alone := last_tag(p, name)
	testing.expect(t, alone, "the one message left is whole")
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 5, 1.0/60)
	testing.expect(t, !s.m.status_open, "Escape closes the dialog")
	// Tab reaches the compact mark and both activation keys open it.
	for key in ([]ui.Key{.Enter, .Space}) {
	 for i := 0; i < 40 && ui.probe_focus_name(p) != name; i += 1 { ui.probe_key(p, .Tab) }
	 testing.expect_value(t, ui.probe_focus_name(p), name)
	 ui.probe_key(p, key)
	 ui.probe_advance(p, 5, 1.0/60)
	 testing.expect(t, s.m.status_open, "keyboard opens the dialog")
	 ui.probe_key(p, .Escape)
	 ui.probe_advance(p, 5, 1.0/60)
	}
	testing.expect(t, ui.probe_click(p, name))
	ui.probe_advance(p, 5, 1.0/60)
	deliver(&s, {generation = 1, state = .Done, target = "/top", nodes = 40})
	testing.expect(t, !s.m.status_open, "the dialog closes when warnings clear")
}

@(test)
unread_folder_paths_update_in_the_warning_dialog :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	deliver(&s, {generation = 1, state = .Scanning, target = "/top", unread = 2})
	s.m.status_open = true
	ui.probe_advance(p, 2, 1.0 / 60)
	ui.probe_deliver(p, query.Unread_Folders{generation = 1}, query.Unread_Folders_Result{generation = 1, paths = {"/top/locked", "/top/empty"}, reasons = {.Permission, .IO}, nodes = {4, 5}})
	ui.probe_advance(p, 3, 1.0 / 60)
	for text in ([]string{"locked", "empty", "Permission denied", "Input/output error"}) {
		testing.expectf(t, ui.probe_tagged(p, text), "missing %s", text)
	}
	ui.probe_deliver(p, query.Unread_Folders{generation = 1}, query.Unread_Folders_Result{generation = 1, paths = {"/top/new"}})
	ui.probe_advance(p, 3, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "new"))
	deliver(&s, {generation = 2, state = .Scanning, target = "/top", unread = 1})
	ui.probe_deliver(p, query.Unread_Folders{generation = 2}, query.Unread_Folders_Result{generation = 1, paths = {"/top/stale"}})
	ui.probe_advance(p, 3, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, "stale"), "a stale generation is never shown")
}

// MIXED is a folder for each cause, in no order: Other goes with Unknown.
@(private = "file")
MIXED_PATHS := [?]string{"/top/a/locked", "/top/b/gone", "/top/moved", "/top/c/disk", "/top/d/deep", "/top/odd", "/top/e/also-locked"}
@(private = "file")
MIXED_REASONS := [?]query.Unread_Reason{.Permission, .Missing, .Changed, .IO, .Too_Long, .Other, .Permission}
@(private = "file")
MIXED_NODES := [?]u32{11, 12, 13, 14, 15, 16, 17}

@(private = "file")
issues_open :: proc(s: ^Status_Rig, state := query.State.Done) {
	status_open(s)
	deliver(s, {generation = 1, state = state, target = "/top", unread = len(MIXED_PATHS)})
	s.m.status_open = true
	ui.probe_advance(&s.h.p, 2, 1.0 / 60)
	ui.probe_deliver(&s.h.p, query.Unread_Folders{generation = 1}, query.Unread_Folders_Result{generation = 1, paths = MIXED_PATHS[:], reasons = MIXED_REASONS[:], nodes = MIXED_NODES[:]})
	ui.probe_advance(&s.h.p, 5, 1.0 / 60)
}

// The folders are grouped by cause under a heading each, the errors first: a
// failing disk, a folder gone and a path too deep, then a refusal, a change
// under the scan and a reason not known. Each folder stands under its own heading.
@(test)
issues_are_grouped_by_cause_errors_first :: proc(t: ^testing.T) {
	s: Status_Rig
	issues_open(&s)
	defer status_close(&s)
	p := &s.h.p
	Group :: struct {
		heading: string,
		names:   []string,
	}
	groups := [?]Group {
		{"Input/output error", {"disk"}},
		{"Path missing or no longer a folder", {"gone"}},
		{"Path is too long", {"deep"}},
		{"Permission denied", {"locked", "also-locked"}},
		{"Folder changed during the scan", {"moved"}},
		{"Reason unavailable; rescan to check", {"odd"}},
	}
	above := f32(-1)
	for group, index in groups {
		heading := ui.probe_bounds(p, group.heading)
		testing.expectf(t, heading.h > 0 && heading.y > above, "%s is under the heading before it: %v", group.heading, heading)
		above = heading.y
		next := f32(1e9)
		if index + 1 < len(groups) {
			next = ui.probe_bounds(p, groups[index + 1].heading).y
		}
		for name in group.names {
			row := ui.probe_bounds(p, name)
			testing.expectf(t, row.y > heading.y && row.y < next, "%s is under %s: %v", name, group.heading, row)
		}
	}
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, tr(.Status_Error)), "an error's mark is named")
	testing.expect(t, strings.contains(said, tr(.Status_Warning)), "a warning's mark is named")
	testing.expect(t, ui.probe_tagged(p, "a/"), "a parent is relative to the place scanned")
}

// Each folder's button shows that folder in the file manager, by its node in
// the scan the list came from; Tab reaches it.
@(test)
show_in_file_manager_locates_the_folder :: proc(t: ^testing.T) {
	s: Status_Rig
	issues_open(&s)
	defer status_close(&s)
	p := &s.h.p
	name := "Show deep in file manager"
	testing.expect(t, ui.probe_click(p, name))
	located, ok := sent(p, command.Locate).?
	testing.expect(t, ok, "Locate is sent")
	testing.expect_value(t, located.entry, command.Entry{generation = 1, node = 15})
	for step := 0; step < 40 && ui.probe_focus_name(p) != name; step += 1 {
		ui.probe_key(p, .Tab)
	}
	testing.expect_value(t, ui.probe_focus_name(p), name)
	testing.expect(t, s.m.status_open, "the dialog stays open")
}

// Rescan in the footer scans the place again, the whole of it, and closes the
// dialog; while a scan runs it does nothing.
@(test)
rescan_in_issues_scans_the_place_again :: proc(t: ^testing.T) {
	s: Status_Rig
	issues_open(&s)
	defer status_close(&s)
	p := &s.h.p
	testing.expect(t, ui.probe_click_top(p, tr(.Rescan)))
	scan, ok := sent(p, command.Scan).?
	testing.expect(t, ok, "Scan is sent")
	testing.expect_value(t, command.text_of(&scan.path), "/top")
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, !s.m.status_open, "the dialog closes")

	running: Status_Rig
	issues_open(&running, .Scanning)
	defer status_close(&running)
	ui.probe_click_top(&running.h.p, tr(.Rescan))
	testing.expect(t, sent(&running.h.p, command.Scan) == nil, "nothing is scanned while a scan runs")
}

@(test)
unread_paths_scroll_to_the_last_folder :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	deliver(&s, {generation = 1, state = .Done, target = "/top", unread = 28})
	s.m.status_open = true
	ui.probe_advance(p, 2, 1.0 / 60)
	paths := make([]string, 28, context.temp_allocator)
	for index in 0 ..< len(paths) {
		paths[index] = fmt.tprintf("/top/folder-%02d", index)
	}
	ui.probe_deliver(p, query.Unread_Folders{generation = 1}, query.Unread_Folders_Result{generation = 1, paths = paths})
	ui.probe_advance(p, 3, 1.0 / 60)
	for index in 0 ..< len(paths) {
		name := fmt.tprintf("folder-%02d", index)
		testing.expectf(t, ui.probe_tagged(p, name), "missing issue %s", name)
	}
	ui.probe_advance(p, 30, 1.0 / 60)
	heading := ui.probe_bounds(p, "Reason unavailable; rescan to check")
	summary := ui.probe_bounds(p, "28 folders could not be read.")
	first := ui.probe_bounds(p, "folder-00")
	ui.probe_scroll_at(p, {first.x + 4, first.y + 4}, 2000)
	ui.probe_advance(p, 3, 1.0 / 60)
	last := ui.probe_bounds(p, "folder-27")
	testing.expect(t, last.y < 700, "last folder is visible after scrolling")
	testing.expect(t, ui.probe_bounds(p, "folder-00").y < first.y, "the rows scroll")
	testing.expect_value(t, ui.probe_bounds(p, "28 folders could not be read."), summary)
	testing.expect_value(t, ui.probe_bounds(p, "Reason unavailable; rescan to check").y, heading.y)
}

@(test)
the_status_is_pinned_to_the_bottom_at_each_size :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	for size in ([]ops.Size{{1000, 700}, {480, 360}}) {
		p.size = size
		progress := query.Progress_Result{generation = 1, state = .Scanning, target = "/top", nodes = 10, bytes = 3000, disk_total = 10000, disk_free = 4000, unread = 2}
		deliver(&s, progress)
		issue := ui.probe_bounds(p, "2 folders could not be read.")
		count, found := last_tag(p, "10 items")
		testing.expect(t, found, "the counters are visible")
		testing.expectf(t, issue.w == 24 && issue.h == 24 && issue.x + issue.w <= size.x && issue.x > size.x - 60, "issue target at right: %v", issue)
		testing.expectf(t, issue.y >= size.y - TOOL && issue.y + issue.h <= size.y, "issue target at bottom: %v", issue)
		testing.expectf(t, count.y >= size.y - TOOL && count.y + count.h <= size.y, "counters at bottom: %v", count)
		chart := ui.probe_bounds(p, "Sunburst")
		progress.state = .Done
		progress.unread = 0
		deliver(&s, progress)
		testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), chart)
		testing.expect(t, ui.probe_bounds(p, "Rescan").y < size.y - TOOL, "rescan remains by the path")
	}
}

@(test)
the_notice_clears_the_bottom_status :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	deliver(&s, {generation = 1, state = .Done, target = "/top", nodes = 10, notice = {id = 1, text = "Saved", failed = true}})
	ui.probe_advance(p, 40, 1.0 / 60)
	toast := ui.probe_bounds(p, "Saved")
	testing.expect(t, toast.h > 0 && toast.y + toast.h < p.size.y - TOOL, "the notice stays above the bar")
}

@(test)
scan_totals_are_only_in_the_status :: proc(t: ^testing.T) {
	s: Status_Rig
	status_open(&s)
	defer status_close(&s)
	p := &s.h.p
	deliver(&s, {generation = 1, state = .Done, target = "/top", nodes = 2, bytes = 3000, disk_total = 10000, disk_free = 4000})
	r := partial_rings(false)
	r.bytes = 3000
	deliver_rings(&s, r)
	entries := []query.Entry{{node = 2, name = "file", bytes = 2000, was = -1}}
	ui.probe_deliver(p, query.Listing{generation = 1, dir = query.ROOT}, query.Listing_Result{generation = 1, dir = 1, crumbs = {{1, "/top"}}, bytes = 3000, was = -1, entries = entries})
	ui.probe_advance(p, 10, 1.0 / 60)
	for label in ([]string{"2 items", "Scanned 3.0 kB", "6.0 kB used", "Free 4.0 kB"}) {
		testing.expectf(t, ui.probe_tagged(p, label), "status reports %s", label)
	}
	testing.expect(t, !ui.probe_tagged(p, "3.0 kB in 1 item"), "contents does not repeat the aggregate")
	testing.expect(t, !ui.probe_tagged(p, "3.0 kB"), "chart does not repeat the aggregate")
	testing.expect(t, ui.probe_tagged(p, "2.0 kB"), "entry size remains")
	deliver(&s, {generation = 1, state = .Done, target = "/top", nodes = 2, disk_total = 10, disk_free = 20})
	testing.expect(t, ui.probe_tagged(p, "0 B used") && ui.probe_tagged(p, "Free 10 B"), "free capacity is clamped to total")
	deliver(&s, {generation = 1, state = .Done, target = "/top", nodes = 2})
	_, found := last_tag(p, "0 B used")
	testing.expect(t, !found, "unknown capacity is omitted")
}
