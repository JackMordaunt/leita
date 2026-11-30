package leita_view

import "core:fmt"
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
	progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3})
	before := ui.probe_bounds(p, "Sunburst")
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{renewal = "The licence did not renew."})
	ui.probe_deliver(p, query.Update{}, query.Update_Result{notice = true, latest = "9.9.9"})
	progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3, storage_problem = "disk full"})
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), before)
	testing.expect(t, ui.probe_tagged(p, "1 of 2"), "two banners apply")
	testing.expect(t, ui.probe_tagged(p, "disk full"), "the most severe first")
	renewal := msg.trf(current(), .Renewal_Failed, "The licence did not renew.")
	testing.expect(t, ui.probe_tagged(p, renewal), "renewal floats separately")
	chart := ui.probe_bounds(p, "Sunburst")
	testing.expect(t, ui.probe_click(p, "Next message"))
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "2 of 2"), "the next")
	testing.expect(t, ui.probe_tagged(p, renewal), "the licence notice remains")
	testing.expect(t, !ui.probe_tagged(p, "disk full"), "and the first is gone")
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), chart)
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

// Each metric explains its own scope, without a combined status tooltip.
@(test)
status_metrics_explain_their_own_scope :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3, bytes = 3000, disk_total = 10000, disk_free = 4000})
	state_bounds := ui.probe_bounds(p, "Done")
	ui.probe_move(p, state_bounds.x + state_bounds.w / 2, state_bounds.y + state_bounds.h / 2)
	ui.probe_advance(p, 40, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "The scan finished."), "the state has its explanation")
	ui.probe_move(p, 5, 690)
	ui.probe_advance(p, 5, 1.0 / 60)
	for item in ([][2]string {
		{"3 items", "Files and folders found in this scan."},
		{"Scanned 3.0 kB", "Space accounted for in the selected scan; incomplete while scanning or when folders cannot be read."},
		{"6.0 kB used", "Space used on the whole drive, including outside this scan and filesystem overhead."},
		{"Free 4.0 kB", "Space available on the drive."},
		{"0.0 s", "Time spent scanning."},
	}) {
		b := ui.probe_bounds(p, item[0])
		testing.expectf(t, b.w > 0, "%s is drawn", item[0])
		ui.probe_move(p, b.x + b.w / 2, b.y + b.h / 2)
		ui.probe_advance(p, 40, 1.0 / 60)
		testing.expectf(t, ui.probe_tagged(p, strings.concatenate({item[0], "\n", item[1]}, context.temp_allocator)), "%s has its explanation", item[0])
		ui.probe_move(p, 5, 690)
		ui.probe_advance(p, 5, 1.0 / 60)
	}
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
	pager := ui.probe_bounds(p, "1 of 2")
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
	two := ui.probe_bounds(p, "2 of 2")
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
	testing.expect(t, ui.probe_click(p, fmt.tprintf("Dismiss %s", renewal)))
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, renewal), "it is gone")
	testing.expect(t, r.m.renewal_seen)
}

// Licence notices float over the chart, stay until dismissed and do not return
// when the same result is delivered again.
@(test)
licence_notices_do_not_move_the_chart_and_stay_dismissed :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = true})
	progress(&r, {generation = 1, state = .Done, target = "/top"})
	chart := ui.probe_bounds(p, "Sunburst")
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true})
	ui.probe_advance(p, 600, 1.0 / 60)
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), chart)
	testing.expect(t, ui.probe_tagged(p, "Your Pro trial has ended"))
	toast_id := r.m.trial_toast
	last_id := r.m.toasts.next_id
	testing.expect(t, ui.probe_click(p, "Add licence"))
	for _ in 0 ..< 30 {
		ui.probe_frame(p)
		testing.expect_value(t, r.m.trial_toast, toast_id)
		testing.expect_value(t, r.m.toasts.next_id, last_id)
		for toast in r.m.toasts.items {
			if toast.id == toast_id {
				testing.expect(t, !toast.leaving, "the action does not start dismissal")
				testing.expect(t, toast.enter.t >= toast.enter.duration, "the enter animation stays finished")
			}
		}
	}
	testing.expect(t, r.m.licence_open)
	testing.expect(t, ui.probe_tagged(p, "Your Pro trial has ended"), "the notice remains after its action")
	r.m.licence_open = false
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_click(p, "Dismiss Your Pro trial has ended"))
	_, dismissed := sent(p, command.Dismiss_Trial).?
	testing.expect(t, dismissed, "explicit dismissal is sent to the host")
	ui.probe_advance(p, 30, 1.0 / 60)
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, "Your Pro trial has ended"))
	testing.expect_value(t, ui.probe_bounds(p, "Sunburst"), chart)
}

// A late settings answer must not flash a previously dismissed trial notice.
@(test)
trial_notice_waits_for_the_saved_dismissal :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	r.m.settings_read = false
	p := &r.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true})
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, "Your Pro trial has ended"))
	ui.probe_deliver(p, query.Settings{}, query.Settings_Result{trial_dismissed = true})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, r.m.settings_read && r.m.trial_seen)
	testing.expect(t, !ui.probe_tagged(p, "Your Pro trial has ended"))
}

// Both controls fit on one line at the minimum width and remain actionable.
@(test)
chart_controls_fit_and_remain_reachable :: proc(t: ^testing.T) {
	for width in ([]f32{480, 700, 1100}) {
		r: Rig
		rig_open(&r, {width, 700})
		progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3})
		p := &r.h.p
		a := ui.probe_bounds(p, "Sunburst")
		b := ui.probe_bounds(p, "Type")
		testing.expectf(t, a.w > 0 && b.w > 0 && a.y == b.y && b.x + b.w <= width, "controls at width %v: %v %v", width, a, b)
		testing.expect(t, ui.probe_click(p, "Type"))
		ui.probe_frame(p)
		testing.expect_value(t, r.m.colour, Colouring.Type)
		rig_close(&r)
	}
}

// The folder control explains its colours on hover without taking a legend row.
@(test)
folder_colour_explanation_is_a_tooltip :: proc(t: ^testing.T) {
	r: Rig
	rig_open(&r)
	defer rig_close(&r)
	p := &r.h.p
	progress(&r, {generation = 1, state = .Done, target = "/top", nodes = 3})
	explanation := tr(.Coloured_By_Folder)
	testing.expect(t, !ui.probe_tagged(p, explanation))
	b := ui.probe_bounds(p, "Folder")
	ui.probe_move(p, b.x + b.w / 2, b.y + b.h / 2)
	ui.probe_advance(p, 40, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, explanation))
}
