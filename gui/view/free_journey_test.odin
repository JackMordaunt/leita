package leita_view

import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../query"

// The product link after a cleanup that fully succeeded, and the entry menu's
// Copy path, drawn headlessly. The rig does not dismiss the offer up front.

@(private = "file")
Journey_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
journey_open :: proc(r: ^Journey_Rig, size: ops.Size) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	r.m.generation = 1
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, size, fonts)
	ui.probe_deliver(
		&r.h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)
	ui.probe_advance(&r.h.p, 4, 1.0 / 60)
}

@(private = "file")
journey_close :: proc(r: ^Journey_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

@(private = "file")
CLEANED :: "Deleted 1 folder."

@(private = "file")
TRASHED :: "Moved notes.txt to the Trash. It still uses disk space until the Trash is emptied."

@(private = "file")
LINK :: "Copy link to Leita"

@(private = "file")
ASK :: "Found Leita useful?"

@(private = "file")
offer :: proc(p: ^ui.Probe, id: u32, text: string, recommend, failed, trashed: bool) {
	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result {
			generation = 1,
			state = .Done,
			target = "/top",
			notice = {
				id = id,
				failed = failed,
				trashed = trashed,
				recommend = recommend,
				text = text,
			},
		},
	)
	ui.probe_advance(p, 4, 1.0 / 60)
}

// A finished scan does not offer the link. A full success does, once, and the
// copy is only the product URL. Dismissing it sends Dismiss_Recommend, and a
// later success does not open it again.
@(test)
a_full_success_offers_the_link_once :: proc(t: ^testing.T) {
	r: Journey_Rig
	journey_open(&r, {1000, 700})
	defer journey_close(&r)
	p := &r.h.p

	testing.expect(t, !ui.probe_tagged(p, LINK), "a finished scan does not offer the link")

	offer(p, 1, CLEANED, true, false, false)
	testing.expect(t, ui.probe_tagged(p, CLEANED), "the cleanup result stays on screen")
	testing.expect(t, ui.probe_tagged(p, ASK), "the offer says what it is for")
	testing.expect(t, ui.probe_tagged(p, LINK), "the link is offered after a full success")
	testing.expect(
		t,
		!rect_meets(ui.probe_bounds(p, LINK), ui.probe_bounds(p, CLEANED)),
		"the link does not cover the cleanup result",
	)
	testing.expect(
		t,
		!rect_meets(ui.probe_bounds(p, ASK), ui.probe_bounds(p, CLEANED)),
		"the question does not cover the cleanup result",
	)
	testing.expect(t, render.headless_png(&r.h, "build/test/leita-free-recommend-desktop.png"))

	testing.expect(t, ui.probe_click(p, LINK))
	ui.probe_advance(p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_clipboard(p), LEITA_LINK)

	// probe_click runs the release frame, which is the one that sends the command.
	// That frame still drew the offer, so the next one is where it is gone.
	testing.expect(t, ui.probe_click(p, "Dismiss link to Leita"))
	_, dismissed := sent(p, command.Dismiss_Recommend).?
	testing.expect(t, dismissed, "dismiss tells the host")
	ui.probe_advance(p, 1, 1.0 / 60)
	testing.expect(t, !r.m.recommend_open)
	testing.expect(t, r.m.recommend_dismissed)
	testing.expect(t, !ui.probe_tagged(p, LINK), "the link leaves")
	testing.expect(t, !ui.probe_tagged(p, ASK), "the question leaves")
	testing.expect(t, ui.probe_tagged(p, CLEANED), "the result stays after dismiss")

	offer(p, 2, CLEANED, true, false, false)
	testing.expect(t, !ui.probe_tagged(p, LINK), "a later success does not offer it again")
	testing.expect(t, !ui.probe_tagged(p, ASK), "a later success does not ask again")
}

// A partial delete and a failure do not offer the link.
@(test)
a_partial_cleanup_does_not_offer_the_link :: proc(t: ^testing.T) {
	r: Journey_Rig
	journey_open(&r, {480, 360})
	defer journey_close(&r)
	p := &r.h.p

	partly := "Deleted 0 folders. 1 could not be deleted in full."
	offer(p, 1, partly, false, true, false)
	testing.expect(t, ui.probe_tagged(p, partly), "the partial result says what failed")
	testing.expect(t, !ui.probe_tagged(p, LINK), "a partial delete does not offer the link")
	testing.expect(t, !ui.probe_tagged(p, ASK), "a partial delete does not ask")
}

// A failure after a success takes the offer down. Praise does not stay beside it.
@(test)
a_later_failure_puts_the_link_away :: proc(t: ^testing.T) {
	r: Journey_Rig
	journey_open(&r, {1000, 700})
	defer journey_close(&r)
	p := &r.h.p

	offer(p, 1, CLEANED, true, false, false)
	testing.expect(t, ui.probe_tagged(p, LINK))
	partly := "Deleted 0 folders. 1 could not be deleted in full."
	offer(p, 2, partly, true, true, false)
	testing.expect(t, ui.probe_tagged(p, partly), "the failure stays")
	testing.expect(t, !ui.probe_tagged(p, LINK), "the link does not stay beside the failure")
	testing.expect(t, !ui.probe_tagged(p, ASK), "the question does not stay beside the failure")
}

// The same successful offer at the narrow size, with only that result up.
@(test)
a_full_success_offers_the_link_when_narrow :: proc(t: ^testing.T) {
	r: Journey_Rig
	journey_open(&r, {480, 360})
	defer journey_close(&r)
	p := &r.h.p

	offer(p, 1, CLEANED, true, false, false)
	testing.expect(t, ui.probe_tagged(p, ASK), "the narrow window still asks")
	testing.expect(t, ui.probe_tagged(p, LINK), "the narrow window still offers the link")
	testing.expect(t, ui.probe_tagged(p, CLEANED))
	testing.expect(
		t,
		!rect_meets(ui.probe_bounds(p, LINK), ui.probe_bounds(p, CLEANED)),
		"the link does not cover the result when the window is narrow",
	)
	testing.expect(
		t,
		!rect_meets(ui.probe_bounds(p, ASK), ui.probe_bounds(p, CLEANED)),
		"the question does not cover the result when the window is narrow",
	)
	testing.expect(t, render.headless_png(&r.h, "build/test/leita-free-recommend-narrow.png"))
}

// Show in Trash stays on the toast when the link is also on screen. Trash
// itself does not offer the link; this frame only checks the two do not overlap.
@(test)
//review:ignore test-no-assertion the assertions are in trash_shot, which each size runs
the_link_does_not_cover_show_in_trash :: proc(t: ^testing.T) {
	shots := [2]struct {
		size: ops.Size,
		path: string,
	} {
		{{1000, 700}, "build/test/leita-free-trash-desktop.png"},
		{{480, 360}, "build/test/leita-free-trash-narrow.png"},
	}
	for shot in shots {
		trash_shot(t, shot.size, shot.path)
	}
}

@(private = "file")
trash_shot :: proc(t: ^testing.T, size: ops.Size, path: string) {
	r: Journey_Rig
	journey_open(&r, size)
	defer journey_close(&r)
	p := &r.h.p

	offer(p, 1, TRASHED, true, false, true)
	testing.expect(t, ui.probe_tagged(p, TRASHED), "the trash result stays")
	testing.expect(t, ui.probe_tagged(p, "Show in Trash"), "Show in Trash stays on the toast")
	testing.expect(t, ui.probe_tagged(p, ASK))
	testing.expect(t, ui.probe_tagged(p, LINK))
	testing.expect(
		t,
		!rect_meets(ui.probe_bounds(p, LINK), ui.probe_bounds(p, "Show in Trash")),
		"the link does not cover Show in Trash",
	)
	testing.expect(
		t,
		!rect_meets(ui.probe_bounds(p, ASK), ui.probe_bounds(p, "Show in Trash")),
		"the question does not cover Show in Trash",
	)
	testing.expect(
		t,
		!rect_meets(ui.probe_bounds(p, LINK), ui.probe_bounds(p, TRASHED)),
		"the link does not cover the trash result",
	)
	testing.expect(t, render.headless_png(&r.h, path), path)
}
