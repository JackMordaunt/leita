package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../msg"
import "../query"

// The scan's status and recovery in a probe: its Stop and Rescan, the idle Scan,
// a failed scan's way on, the one banner slot, and the window too narrow for the
// side column.

@(private = "file")
Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
rig_open :: proc(r: ^Rig, size: ops.Size = {1000, 700}) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, size, fonts)
}

@(private = "file")
rig_close :: proc(r: ^Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

@(private = "file")
progress :: proc(r: ^Rig, prog: query.Progress_Result) {
	ui.probe_deliver(&r.h.p, query.Progress{}, prog)
	ui.probe_advance(&r.h.p, 4, 1.0 / 60)
}

// The Stop button beside the spinner is the Rescan button once the scan is done:
// the same box, and the chart under it has not moved.
@(test)
stop_becomes_rescan_in_the_same_slot :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	progress(&r, {generation = 1, state = .Scanning, target = "/top", nodes = 3})
	stop := ui.probe_bounds(p, "Stop")
	chart := ui.probe_bounds(p, "Sunburst")
	testing.expect(t, stop.w > 0 && stop.h > 0, "Stop is drawn beside the spinner")
	testing.expect(t, ui.probe_click(p, "Stop"))
	_, stopped := sent(p, command.Stop).?
	testing.expect(t, stopped, "it stops the scan")

	progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3})
	testing.expect_value(t, ui.probe_bounds(p, "Rescan"), stop)
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), chart)
	testing.expect_value(t, ui.probe_bounds(p, "Stop").w, 0)
}

// Before a scan the one Primary button scans what the bar names.
@(test)
the_idle_screen_has_a_scan_button :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	ui.text_set(&r.m.path, "/top")
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_bounds(p, "Scan").w > 0, "Scan is drawn")
	testing.expect(t, ui.probe_click(p, "Scan"))
	scan, ok := sent(p, command.Scan).?
	testing.expect(t, ok, "it scans")
	testing.expect_value(t, command.text_of(&scan.path), "/top")
}

// A scan that failed with nothing read offers the same place again and another,
// and its counters do not claim items it did not read.
@(test)
a_failed_scan_offers_a_way_on :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	progress(&r, {generation = 1, state = .Failed, target = "/top", problem = "permission denied", engine = "walk"})
	testing.expect(t, ui.probe_tagged(p, "Choose a folder to scan"), "another place")
	testing.expect(t, !ui.probe_tagged(p, "0 items"), "no items are counted")
	testing.expect(t, ui.probe_click(p, "Try again"))
	scan, ok := sent(p, command.Scan).?
	testing.expect(t, ok, "it scans again")
	testing.expect_value(t, command.text_of(&scan.path), "/top")
}

// Banners share one slot: the most severe, then "2 of 3" after the button to the
// next, the chart under them as far down for any of them.
@(test)
banners_share_one_slot :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{renewal = "The licence did not renew."})
	ui.probe_deliver(p, query.Update{}, query.Update_Result{notice = true, latest = "9.9.9"})
	progress(&r, {generation = 1, state = .Done, target = "/top", storage_problem = "disk full"})
	testing.expect(t, ui.probe_tagged(p, "1 of 4"), "four banners apply")
	testing.expect(t, ui.probe_tagged(p, "disk full"), "the most severe first")
	renewal := msg.trf(current(), .Renewal_Failed, "The licence did not renew.")
	testing.expect(t, !ui.probe_tagged(p, renewal), "one at a time")
	chart := ui.probe_bounds(p, "Sunburst")
	testing.expect(t, ui.probe_click(p, "Next message"))
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "2 of 4"), "the next")
	testing.expect(t, ui.probe_tagged(p, renewal), "is the licence's")
	testing.expect(t, !ui.probe_tagged(p, "disk full"), "and the first is gone")
	testing.expect(t, ui.probe_bounds(p, "Sunburst").y > 0 && chart.y > 0, "the chart is drawn")
}

// A window too narrow for the side column offers it in the chart's place.
@(test)
a_narrow_window_reaches_its_contents :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r, {480, 700})
	defer rig_close(&r)
	p := &r.h.p
	progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3})
	testing.expect(t, ui.probe_bounds(p, "Show contents").w > 0, "a button names the lists")
	testing.expect(t, !ui.probe_tagged(p, "Largest files in top"), "they are not beside the chart")
	testing.expect(t, ui.probe_click(p, "Show contents"))
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_bounds(p, "Show chart").w > 0, "and back")
	testing.expect(t, ui.probe_tagged(p, "Largest files in top"), "the lists are drawn")
	testing.expect(t, ui.probe_click(p, "Show chart"))
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_bounds(p, "Show contents").w > 0)
}

// Colouring by type names the grey too.
@(test)
the_type_legend_names_the_grey :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	r.m.colour = .Type
	progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3})
	testing.expect(t, ui.probe_tagged(p, "Folders and other"), "the grey has an entry")
}

// The counters' tooltip says how the scan read its place; no line of the status
// does, and a scan that failed says nothing of it.
@(test)
how_a_scan_read_is_the_counters_tooltip_only :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	whole := "Read whole: first scan of this place"
	done := query.Progress_Result {
		generation = 1,
		state      = .Done,
		target     = "/top",
		nodes      = 3,
		kept       = true,
		why        = "first scan of this place",
	}
	progress(&r, done)
	testing.expect(t, !ui.probe_tagged(p, whole), "no line says how the scan read")
	counters := ""
	for name in ui.probe_names(p) {
		if strings.has_prefix(name, "3 items") {
			counters = name
		}
	}
	b := ui.probe_bounds(p, counters)
	testing.expect(t, b.w > 0, "the counters are drawn")
	ui.probe_move(p, b.x + b.w / 2, b.y + b.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, whole), "the tooltip says it")

	ui.probe_move(p, 5, 690)
	ui.probe_advance(p, 5, 1.0 / 60)
	failed := done
	failed.state, failed.problem = .Failed, "permission denied"
	progress(&r, failed)
	testing.expect(t, !ui.probe_tagged(p, whole), "a failed scan shows nothing of it")
	b = ui.probe_bounds(p, counters)
	ui.probe_move(p, b.x + b.w / 2, b.y + b.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, whole), "nor in a tooltip")
}

// The pager is in the banner, in its top-right corner by the dismiss ×, so the
// banner keeps the one height whatever the count.
@(test)
the_banner_pager_is_inside_the_banner :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{renewal = "The licence did not renew."})
	ui.probe_deliver(p, query.Update{}, query.Update_Result{notice = true, latest = "9.9.9"})
	progress(&r, {generation = 1, state = .Done, target = "/top", storage_problem = "disk full"})
	pager := ui.probe_bounds(p, "1 of 4")
	dismiss := ui.probe_bounds(p, "Dismiss banner")
	testing.expect(t, pager.w > 0 && dismiss.w > 0, "both are drawn")
	region := ops.Rect{}
	for n in ui.probe_current(p).nodes {
		if n.semantics.role == .Region && n.semantics.label == "Settings or history cannot be saved" {
			region = n.rect
		}
	}
	testing.expect(t, region.w > 0, "the banner is a region")
	testing.expect(t, pager.y >= region.y && pager.y + pager.h <= region.y + region.h, "inside the banner")
	testing.expect(t, pager.x + pager.w <= dismiss.x, "left of the ×")
	testing.expect(t, pager.y - region.y < 20, "in its top row")
	testing.expect(t, ui.probe_click(p, "Next message"))
	ui.probe_advance(p, 4, 1.0 / 60)
	two := ui.probe_bounds(p, "2 of 4")
	testing.expect(t, two.w > 0 && two.y - region.y < 20, "the next banner has it in the same corner")
	testing.expect_value(t, two.x + two.w, pager.x + pager.w)
}

// The renewal banner is dismissed like the others, for this start.
@(test)
the_renewal_banner_can_be_dismissed :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{renewal = "The licence did not renew.", unlocked = true})
	progress(&r, {generation = 1, state = .Done, target = "/top"})
	renewal := msg.trf(current(), .Renewal_Failed, "The licence did not renew.")
	testing.expect(t, ui.probe_tagged(p, renewal), "the renewal banner shows")
	testing.expect(t, ui.probe_click(p, "Dismiss banner"))
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, renewal), "it is gone")
	testing.expect(t, r.m.renewal_seen)
}
