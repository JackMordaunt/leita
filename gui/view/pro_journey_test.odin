package leita_view

import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../query"

@(private = "file")
journey_frame :: proc(gtx: ^ui.Ctx, user: rawptr) {
	view(gtx, (^Model)(user))
}

@(private = "file")
journey_open :: proc(m: ^Model, h: ^render.Headless) {
	model_init(m, "/top")
	m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(h, journey_frame, m, {1100, 700}, fonts)
	ui.probe_deliver(
		&h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	m.generation = 1
}

// Change with nothing earlier to compare does not start the evaluation, does
// not switch colour, and says what is needed. An earlier snapshot that did not
// load is not treated as no earlier scan, and does not start it either.
@(test)
a_change_without_a_usable_earlier_scan_does_not_start_the_evaluation :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	journey_open(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = false})
	ui.probe_deliver(
		&h.p,
		query.History{generation = 1},
		query.History_Result{generation = 1, kept = true, ready = true},
	)
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Free"))
	testing.expect(t, ui.probe_tagged(&h.p, "This scan is saved."))
	testing.expect(t, ui.probe_click(&h.p, "Change"))
	_, began := sent(&h.p, command.Begin_Trial).?
	testing.expect(t, !began, "Change with nothing earlier does not start the evaluation")
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, m.colour, Colouring.Folder)
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)
	testing.expect(t, !m.licence_open)
	testing.expect(t, !m.export_picking)
	testing.expect(
		t,
		ui.probe_tagged(&h.p, "Scan this folder again, then choose Change to compare the two. That starts the Pro trial."),
	)
	testing.expect(
		t,
		!ui.probe_tagged(&h.p, "No earlier scan of this folder yet: the next scan will be compared with this one"),
	)
	testing.expect(t, ui.probe_tagged(&h.p, "Free"))

	// A listed snapshot whose body did not load is not "no earlier scan".
	m.compare_note = nil
	earlier := []query.Snapshot{{id = 7, taken = 1_700_000_000, bytes = 10, items = 1}}
	ui.probe_deliver(
		&h.p,
		query.History{generation = 1},
		query.History_Result {
			generation = 1,
			kept = true,
			ready = true,
			snapshots = earlier[:],
			failed = true,
		},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "An earlier scan of this folder is saved, but it could not be read. Nothing is compared, and the Pro trial is not started."))
	testing.expect(
		t,
		!ui.probe_tagged(&h.p, "No earlier scan of this folder yet: the next scan will be compared with this one"),
	)
	testing.expect(t, ui.probe_click(&h.p, "Change"))
	_, began = sent(&h.p, command.Begin_Trial).?
	testing.expect(t, !began, "an unreadable earlier scan does not start the evaluation")
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, m.colour, Colouring.Folder)
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)
	testing.expect(t, ui.probe_tagged(&h.p, "Free"))
}

// Change starts the evaluation once an earlier snapshot loaded, and selects
// Change when that answer says Pro is open. It does not write a report.
@(test)
a_change_with_an_earlier_scan_starts_the_evaluation_once :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	journey_open(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	earlier := []query.Snapshot{{id = 7, taken = 1_700_000_000, bytes = 10, items = 1}}
	compared := query.Snapshot{id = 7, taken = 1_700_000_000, bytes = 10, items = 1}
	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = false})
	ui.probe_deliver(
		&h.p,
		query.History{generation = 1},
		query.History_Result {
			generation = 1,
			kept = true,
			ready = true,
			snapshots = earlier[:],
			compared = compared,
		},
	)
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "An earlier scan of this folder is saved."))
	testing.expect(t, ui.probe_click(&h.p, "Change"))
	_, began := sent(&h.p, command.Begin_Trial).?
	testing.expect(t, began, "Change with an earlier scan starts the evaluation")
	testing.expect_value(t, m.colour, Colouring.Folder)
	testing.expect_value(t, m.pro_intent, Pro_Intent.Change)
	testing.expect(t, !m.licence_open)
	_, exported := sent(&h.p, command.Export).?
	testing.expect(t, !exported, "Change does not write a report")

	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result{unlocked = true, trial_begun = true, trial_left = 30},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, m.colour, Colouring.Change)
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)
	testing.expect(t, !m.export_picking)
}

// An evaluation that is already open still selects Change, including when this
// scan has nothing earlier. That does not ask the host to start it again.
@(test)
an_open_evaluation_still_selects_change :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	journey_open(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result{unlocked = true, trial_begun = true, trial_left = 12},
	)
	ui.probe_deliver(
		&h.p,
		query.History{generation = 1},
		query.History_Result{generation = 1, kept = true, ready = true},
	)
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_click(&h.p, "Change"))
	_, began := sent(&h.p, command.Begin_Trial).?
	testing.expect(t, !began)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, m.colour, Colouring.Change)
	testing.expect(
		t,
		ui.probe_tagged(&h.p, "No earlier scan of this folder yet: the next scan will be compared with this one"),
	)
}

// PDF stays in the dialog until the evaluation is open, then opens again on the
// same format without the save dialog. Cancel forgets that request.
@(test)
a_fresh_pdf_waits_to_be_saved_until_the_evaluation_is_open :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	journey_open(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = false})
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	m.export_format = .Pdf
	m.export_open = true
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(&h.p, "Get Pro…"))
	testing.expect(t, ui.probe_click_top(&h.p, "Export"))
	_, began := sent(&h.p, command.Begin_Trial).?
	testing.expect(t, began, "PDF asks the host to start the evaluation")
	testing.expect(t, m.export_open, "the dialog stays open")
	testing.expect(t, !m.export_picking, "the save dialog waits")
	testing.expect_value(t, m.export_format, command.Export_Format.Pdf)
	testing.expect_value(t, m.pro_intent, Pro_Intent.Report)
	_, exported := sent(&h.p, command.Export).?
	testing.expect(t, !exported)

	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result{unlocked = true, trial_begun = true, trial_left = 30},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, m.export_open)
	testing.expect(t, !m.export_picking, "opening Pro does not save the report")
	testing.expect_value(t, m.export_format, command.Export_Format.Pdf)
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)

	m.pro_intent = .Report
	m.pro_intent_scan = m.generation
	m.export_open = true
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_click(&h.p, "Cancel"))
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, !m.export_open)
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)
}

// Closing the licence forgets a waiting action. A new scan does too. A licence
// that covers this build selects the waiting colour and does not save a report.
@(test)
closing_the_licence_or_a_new_scan_forgets_a_waiting_action :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	journey_open(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result{unlocked = false, trial_begun = true},
	)
	m.pro_intent = .Change
	m.pro_intent_scan = 1
	m.licence_open = true
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect_value(t, m.colour, Colouring.Folder)
	testing.expect(t, ui.probe_click(&h.p, "Close"))
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, !m.licence_open)
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)

	m.pro_intent = .Report
	m.pro_intent_scan = 1
	m.export_format = .Html
	m.export_open = true
	ui.probe_deliver(
		&h.p,
		query.Progress{},
		query.Progress_Result{generation = 2, state = .Done, target = "/top"},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, m.generation, u32(2))
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)
	testing.expect(t, !m.export_open, "a new scan closes the export dialog")
	testing.expect(t, !m.export_picking)

	m.generation = 2
	m.pro_intent = .Change
	m.pro_intent_scan = 2
	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result {
			licensed = true,
			unlocked = true,
			trial_begun = true,
			licensee = "Ada",
		},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, m.colour, Colouring.Change)
	testing.expect_value(t, m.pro_intent, Pro_Intent.None)
	testing.expect(t, !m.export_picking)
}

// Folder colouring says a finished scan was saved, or that an earlier one is
// already kept. It does not say there is no earlier scan when one is listed,
// and it says nothing while the scan is still running.
@(test)
a_saved_scan_is_named_without_claiming_a_comparison :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	journey_open(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)
	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = false})

	ui.probe_deliver(
		&h.p,
		query.History{generation = 1},
		query.History_Result{generation = 1, kept = true, ready = true},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "This scan is saved."))
	testing.expect(t, !ui.probe_tagged(&h.p, "No earlier scan of this folder yet: the next scan will be compared with this one"))

	earlier := []query.Snapshot{{id = 7, taken = 1_700_000_000, bytes = 10, items = 1}}
	ui.probe_deliver(
		&h.p,
		query.History{generation = 1},
		query.History_Result{generation = 1, kept = true, ready = true, snapshots = earlier[:]},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "An earlier scan of this folder is saved."))
	testing.expect(t, !ui.probe_tagged(&h.p, "No earlier scan of this folder yet: the next scan will be compared with this one"))

	m.colour = .Change
	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result{unlocked = true, trial_begun = true, trial_left = 30},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Compare with…"))
	testing.expect(t, !ui.probe_tagged(&h.p, "No earlier scan of this folder yet: the next scan will be compared with this one"))

	ui.probe_deliver(
		&h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Scanning, target = "/top"},
	)
	m.colour = .Folder
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(&h.p, "This scan is saved."))
	testing.expect(t, !ui.probe_tagged(&h.p, "An earlier scan of this folder is saved."))
}
