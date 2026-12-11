package leita_view

import "core:fmt"
import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../../version"
import "../command"
import "../msg"
import "../query"

@(private = "file")
Licence_Case :: struct {
	m:      Model,
	frames: [dynamic]bool, // what unlocked said before each frame was drawn
}

@(private = "file")
licence_frame :: proc(gtx: ^ui.Ctx, user: rawptr) {
	c := (^Licence_Case)(user)
	append(&c.frames, unlocked(gtx, &c.m))
	view(gtx, &c.m)
}

// Pro is open on the first frame, before the host can have answered; after it,
// a host that has not answered leaves Pro locked. Export still opens: a CSV of
// this scan is free, and a locked window starts on that format. Once the host
// says Pro is on, Export opens on whatever format was left.
@(test)
no_licence_answer_is_locked_after_the_first_frame :: proc(t: ^testing.T) {
	c: Licence_Case
	c.frames = make([dynamic]bool, context.temp_allocator)
	model_init(&c.m, "/top")
	c.m.settings_read = true
	defer model_destroy(&c.m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, licence_frame, &c, {1000, 700}, fonts)
	defer render.headless_destroy(&h)
	ui.probe_deliver(
		&h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	if testing.expect(t, len(c.frames) >= 2) {
		testing.expect(t, c.frames[0], "the first frame is unlocked")
		testing.expect(t, !c.frames[len(c.frames) - 1], "after it, no answer is locked")
	}

	testing.expect(t, choose(&h.p, &c.m, "Export"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, c.m.export_open, "no licence still opens export")
	testing.expect(t, !c.m.licence_open, "and not the licence dialog")
	// No stored evaluation is not an ended trial: PDF stays selected, and Export
	// does not save it or open the licence until the host has answered.
	testing.expect_value(t, c.m.export_format, command.Export_Format.Pdf)
	testing.expect(t, !ui.probe_tagged(&h.p, "Get Pro…"), "no stored evaluation is not an ended trial")
	testing.expect(t, ui.probe_click_top(&h.p, "Export"))
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, c.m.export_open, "the dialog stays open")
	testing.expect(t, !c.m.export_picking, "a PDF is not saved before the host has answered")
	testing.expect(t, !c.m.licence_open)

	c.m.export_open = false
	c.m.licence_open = false
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = true, trial_left = 30})
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, choose(&h.p, &c.m, "Export"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, c.m.export_open, "unlocked, Export opens")
}

@(private = "file")
rights_frame :: proc(gtx: ^ui.Ctx, user: rawptr) {
	view(gtx, (^Model)(user))
}

// The licence dialog names the paid-through date and this build's rights.
// The date is not the evaluation ending.
@(test)
the_licence_dialog_names_paid_through_and_this_build :: proc(t: ^testing.T) {
	m: Model
	model_init(&m, "/top")
	m.settings_read = true
	m.licence_open = true
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, rights_frame, &m, {1000, 700}, fonts)
	defer render.headless_destroy(&h)
	ui.probe_deliver(
		&h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)
	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result {
			licensed = true,
			unlocked = true,
			licensee = "Ada",
			tier = "Pro",
			order = "ord_7",
			issued = "2026-10-19T12:00:00Z",
			paid_through = "2027-10-19T00:00:00Z",
			release_at = "2026-10-01T00:00:00Z",
			build_covered = true,
		},
	)
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(
			&h.p,
			"Updates released through 19 Oct 2027 are included. Pro is yours to keep in this version.",
		),
	)
	testing.expect(t, !ui.probe_tagged(&h.p, "Your Pro trial has ended"))

	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result {
			licensed = true,
			unlocked = false,
			licensee = "Ada",
			tier = "Pro",
			order = "ord_7",
			issued = "2026-10-19T12:00:00Z",
			paid_through = "2027-10-19T00:00:00Z",
			release_at = "2028-01-01T00:00:00Z",
			build_covered = false,
		},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(
			&h.p,
			"Updates released through 19 Oct 2027 are included. This version (1 Jan 2028) was released after your update coverage. Your covered versions keep Pro.",
		),
	)
	testing.expect(
		t,
		!ui.probe_tagged(&h.p, "expired"),
		"the paid-through date is not called an expiry",
	)

	ui.probe_deliver(
		&h.p,
		query.Licence{},
		query.Licence_Result {
			licensed = true,
			unlocked = false,
			licensee = "Ada",
			paid_through = "2027-10-19T00:00:00Z",
		},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(
			&h.p,
			"Updates released through 19 Oct 2027 are included. This build has no release date, so that date does not cover it.",
		),
	)
}

// The key exchange stays usable in a small window, including a refusal that
// makes the body longer. The action buttons stay on screen while the body scrolls.
@(test)
the_licence_dialog_keeps_its_actions_in_a_small_window :: proc(t: ^testing.T) {
	for scenario in ([]struct {
			dark:   bool,
			height: f32,
		}{{false, 360}, {true, 360}, {false, 720}, {true, 720}}) {
		dark, height := scenario.dark, scenario.height
		m: Model
		model_init(&m, "/top")
		m.settings_read = true
		m.licence_open = true
		ui.text_set(&m.licence_text, "FIXTURE-KEY")
		pin_theme(&m, dark)
		defer model_destroy(&m)
		fonts := []ops.Font_Ref {
			{0, ui.default_font(), 400},
			{1, ui.default_font(), 500},
			{2, ui.default_font(), 600},
			{3, ui.default_font(), 400},
		}
		h: render.Headless
		render.headless_init(&h, rights_frame, &m, {480, height}, fonts)
		defer render.headless_destroy(&h)
		ui.probe_deliver(
			&h.p,
			query.Progress{},
			query.Progress_Result{generation = 1, state = .Done, target = "/top"},
		)
		result := query.Licence_Result {
			trial_left = 30,
			unlocked   = true,
		}
		ui.probe_deliver(&h.p, query.Licence{}, result)
		ui.probe_advance(&h.p, 30, 1.0 / 60)
		for failed in ([]bool{false, true}) {
			if failed {
				m.licence_answered = true
				result.problem = "Leita could not reach the licence server. Check the connection, or open the licence file from your receipt instead."
				result.offered += 1
				ui.probe_deliver(&h.p, query.Licence{}, result)
				ui.probe_advance(&h.p, 5, 1.0 / 60)
			}
			for name in ([]string{"Add licence", "Close"}) {
				hit, found := ui.probe_find_top(&h.p, name)
				if !testing.expectf(t, found, "%s is drawn", name) {continue}
				box := ops.transform_rect(hit.transform, ops.shape_bounds(&h.p.scene, hit.shape))
				testing.expectf(
					t,
					box.x >= 0 && box.x + box.w <= 480 && box.y >= 0 && box.y + box.h <= height,
					"%s is inside the window: %v (dark=%v, refusal=%v)",
					name,
					box,
					dark,
					failed,
				)
			}
			// A wheel over the dialog reaches the key field. A tag alone would
			// pass even if the field were clipped outside its scroll viewport.
			ui.text_set(&m.licence_text, "")
			for i := 0; i < 20; i += 1 {
				field, found := ui.probe_find_top(&h.p, "Licence to add")
				box := ops.transform_rect(
					field.transform,
					ops.shape_bounds(&h.p.scene, field.shape),
				)
				under, visible := ui.hit_test(
					ui.probe_current(&h.p),
					{box.x + box.w / 2, box.y + box.h / 2},
					.Press,
				)
				if found && visible && under.area == field.area {
					ui.probe_click(&h.p, "Licence to add")
					break
				}
				ui.probe_scroll_at(&h.p, {240, height / 2}, 1)
				ui.probe_advance(&h.p, 10, 1.0 / 60)
			}
			testing.expect_value(t, ui.probe_focus_name(&h.p), "Licence to add")
			ui.probe_type(&h.p, "FIXTURE-KEY")
			ui.probe_frame(&h.p)
			testing.expect_value(t, ui.text_string(&m.licence_text), "FIXTURE-KEY")
		}
		testing.expect(t, ui.probe_click_top(&h.p, "Close"))
		ui.probe_frame(&h.p)
		testing.expect(t, !m.licence_open, "the visible Close button closes the dialog")
	}
}

// The default and a typical activation refusal fit without scrolling. Probe
// the actual hit tree: a tag alone can also name a clipped widget.
@(test)
licence_form_and_summary_fit_without_scrolling :: proc(t: ^testing.T) {
	for size in ([]ops.Size{{1000, 700}, {360, 640}}) {
		m: Model
		model_init(&m, "/top")
		m.settings_read = true
		m.licence_open = true
		defer model_destroy(&m)
		faces := fonts()
		defer delete(faces)
		h: render.Headless
		render.headless_init(&h, rights_frame, &m, size, faces)
		defer render.headless_destroy(&h)
		ui.probe_deliver(&h.p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
		result := query.Licence_Result{trial_left = 30, unlocked = true}
		for refusal in ([]bool{false, true}) {
			if refusal {
				m.licence_answered = true
				result.problem = "Leita could not reach the licence server. Check the connection, or open the licence file from your receipt instead."
			}
			ui.probe_deliver(&h.p, query.Licence{}, result)
			ui.text_set(&m.licence_text, "FIXTURE-KEY")
			ui.probe_advance(&h.p, 30, 1.0 / 60)
			for name in ([]string{"Licence to add", "Add licence", "Open licence file", "Buy a licence", "Close"}) {
				hit, found := ui.probe_find_top(&h.p, name)
				if !testing.expectf(t, found, "%s is drawn", name) {continue}
				box := ops.transform_rect(hit.transform, ops.shape_bounds(&h.p.scene, hit.shape))
				under, visible := ui.hit_test(ui.probe_current(&h.p), {box.x + box.w / 2, box.y + box.h / 2}, .Press)
				testing.expectf(t, visible && under.area == hit.area, "%s is visible without scrolling at %v (refusal=%v): %v", name, size, refusal, box)
			}
			footer := ui.probe_bounds(&h.p, "Buy a licence")
			testing.expect(t, footer.x < ui.probe_bounds(&h.p, "Close").x - footer.w, "Buy is at the footer's start, Close at its end")
			for name in ([]string{tr(.Licence_Pro_Adds), "Pro trial: 30 days left."}) {
				box := ui.probe_bounds(&h.p, name)
				testing.expectf(t, box.w > 0 && box.h > 0 && box.x >= 0 && box.x + box.w <= size.x && box.y >= 0 && box.y + box.h <= footer.y,
					"%s fits above the footer without scrolling at %v (refusal=%v): %v", name, size, refusal, box)
			}
			testing.expect(t, !ui.probe_tagged(&h.p, tr(.Licence_Terms)), "full terms start collapsed")
			trial := ui.probe_bounds(&h.p, "Pro trial: 30 days left.")
			testing.expectf(t, trial.y + trial.h <= ui.probe_bounds(&h.p, "Licence to add").y,
				"the trial countdown sits in the header, above the key field at %v: %v", size, trial)
		}
		testing.expect(t, ui.probe_click_top(&h.p, "Licence to add"))
		ui.probe_key(&h.p, .A, {ui.SHORTCUT})
		ui.probe_type(&h.p, "NEW-KEY")
		ui.probe_frame(&h.p)
		testing.expect_value(t, ui.text_string(&m.licence_text), "NEW-KEY")
		testing.expect(t, ui.probe_click_top(&h.p, "Add licence"))
		testing.expect(t, m.licence_waiting != nil, "the prominent action submits the key")
		_, found := ui.probe_find_top(&h.p, tr(.Licence_More))
		testing.expect(t, !found, "a free copy has no disclosure")
		c, _ := ui.probe_center(&h.p, tr(.Licence_Key_About))
		ui.probe_move(&h.p, c.x, c.y)
		ui.probe_advance(&h.p, 10, 1.0 / 60)
		testing.expect(t, ui.probe_tagged(&h.p, msg.trf(current(), .Licence_Privacy, version.PRODUCT)), "the info icon's tooltip says what happens to the key")
		testing.expect(t, ui.probe_click_top(&h.p, "Close"))
		ui.probe_frame(&h.p)
		testing.expect(t, !m.licence_open)
	}
}

// Enter in the key field submits it, as Add licence does.
@(test)
enter_in_the_key_field_submits_it :: proc(t: ^testing.T) {
	m: Model
	model_init(&m, "/top")
	m.settings_read = true
	defer model_destroy(&m)

	faces := fonts()
	defer delete(faces)

	h: render.Headless
	render.headless_init(&h, rights_frame, &m, {1000, 700}, faces)
	defer render.headless_destroy(&h)

	ui.probe_deliver(&h.p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{trial_left = 30, unlocked = true})
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	licence_show(&m)
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect_value(t, ui.probe_focus_name(&h.p), "Licence to add")
	ui.probe_key(&h.p, .Enter)
	ui.probe_frame(&h.p)
	testing.expect(t, m.licence_waiting == nil, "an empty field submits nothing")
	ui.probe_type(&h.p, "FIXTURE-KEY")
	ui.probe_key(&h.p, .Enter)
	ui.probe_frame(&h.p)
	testing.expect(t, m.licence_waiting != nil, "Enter offers the key")
}

// A licensed copy keeps its key field behind Replace the licence.
@(test)
a_licensed_copy_reveals_the_key_field_on_request :: proc(t: ^testing.T) {
	m: Model
	model_init(&m, "/top")
	m.settings_read = true
	defer model_destroy(&m)

	faces := fonts()
	defer delete(faces)
	h: render.Headless
	render.headless_init(&h, rights_frame, &m, {1000, 700}, faces)
	defer render.headless_destroy(&h)

	ui.probe_deliver(&h.p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{licensed = true, unlocked = true, licensee = "Ada", tier = "Pro", order = "ord_7", issued = "2026-10-19T12:00:00Z"})
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	licence_show(&m)
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	_, found := ui.probe_find_top(&h.p, "Licence to add")
	testing.expect(t, !found, "the key field starts hidden")
	testing.expect(t, ui.probe_click_top(&h.p, tr(.Replace_Licence)))
	ui.probe_advance(&h.p, 5, 1.0 / 60)
	_, found = ui.probe_find_top(&h.p, "Licence to add")
	testing.expect(t, found, "Replace the licence reveals it")
	testing.expect_value(t, ui.probe_focus_name(&h.p), "Licence to add")
	testing.expect(t, !ui.probe_tagged(&h.p, "order ord_7"), "the order stays out of the headline")
	testing.expect(t, ui.probe_tagged(&h.p, msg.trf(current(), .Licence_Details, "Pro", "ord_7", "19 Oct 2026")), "the details give the order and the issue date")
	testing.expect(t, !ui.probe_tagged(&h.p, tr(.Licence_Terms)), "the terms wait behind the icon")
	c, _ := ui.probe_center(&h.p, tr(.Licence_More))
	ui.probe_move(&h.p, c.x, c.y)
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, tr(.Licence_Terms)), "the icon's tooltip holds the terms")
}

// Adding a key is a fixed layout: the button keeps its label and width and
// its row and the controls around it stay where they were, with a spinner in
// the icon's place, from idle to adding and back.
@(test)
adding_a_licence_moves_nothing :: proc(t: ^testing.T) {
	m: Model
	model_init(&m, "/top")
	m.settings_read = true
	m.licence_open = true
	defer model_destroy(&m)

	faces := fonts()
	defer delete(faces)

	h: render.Headless
	render.headless_init(&h, rights_frame, &m, {1000, 700}, faces)
	defer render.headless_destroy(&h)
	ui.probe_deliver(&h.p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{trial_left = 30, unlocked = true})
	ui.text_set(&m.licence_text, "FIXTURE-KEY")
	ui.probe_advance(&h.p, 60, 1.0 / 60)
	// The busy button is disabled and named "Adding…", so it is read from the
	// semantic dump, as "at x,y wxh", rather than found by tag.
	Boxes :: struct {
		add:   string,
		rest: [3]ops.Rect,
	}
	boxes :: proc(h: ^render.Headless, add: string) -> Boxes {
		return {semantic_box(&h.p, add), {ui.probe_bounds(&h.p, "Open licence file"), ui.probe_bounds(&h.p, "Licence to add"), ui.probe_bounds(&h.p, "Close")}}
	}
	idle := boxes(&h, "Add licence")
	testing.expect(t, idle.add != "", "the button is in the dump")
	for activating in ([]bool{true, false}) {
		ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{trial_left = 30, unlocked = true, activating = activating})
		for _ in 0 ..< 3 {
			ui.probe_advance(&h.p, 4, 1.0 / 60)
			now := boxes(&h, "Adding…" if activating else "Add licence")
			testing.expectf(t, now == idle, "activating=%v moved something: %v, was %v", activating, now, idle)
		}
	}
}

// semantic_box is where the semantic dump puts the button named name, as
// "x,y wxh" in whole points, "" when there is none.
@(private)
semantic_box :: proc(p: ^ui.Probe, name: string) -> string {
	said := ui.probe_semantics(p, context.temp_allocator)
	at := strings.index(said, fmt.tprintf("button %q", name))
	if at < 0 {
		return ""
	}
	line := said[at:]
	if nl := strings.index(line, "\n"); nl >= 0 {
		line = line[:nl]
	}
	i := strings.last_index(line, " at ")
	return line[i + 4:] if i >= 0 else ""
}

// licence_headless is the whole window with the licence dialog open on a
// headless window of size.
@(private)
licence_headless :: proc(m: ^Model, h: ^render.Headless, size: ops.Size, r: query.Licence_Result) {
	model_init(m, "/top")
	m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(h, rights_frame, m, size, fonts)
	ui.probe_deliver(&h.p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
	ui.probe_deliver(&h.p, query.Licence{}, r)
	licence_show(m)
	ui.probe_advance(&h.p, 10, 1.0 / 60)
}

// An error is about the text it answered: typing again takes it away. A
// licensed copy that is replacing its licence can go back with Cancel, and
// Escape does the same instead of closing the dialog.
@(test)
the_licence_error_clears_when_the_key_changes_and_replace_can_cancel :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	licence_headless(&m, &h, {1000, 700}, query.Licence_Result{trial_left = 30, unlocked = true, problem = "That is not a key."})
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	m.licence_answered = true
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "That is not a key."), "the refusal is shown")
	testing.expect(t, ui.probe_click_top(&h.p, "Licence to add"))
	ui.probe_type(&h.p, "x")
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(&h.p, "That is not a key."), "typing clears it")

	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{licensed = true, unlocked = true, licensee = "Ada"})
	m.licence_replace = true
	ui.probe_advance(&h.p, 6, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(&h.p, "Cancel"), "replace mode has Cancel")
	ui.probe_advance(&h.p, 6, 1.0 / 60)
	testing.expect(t, !m.licence_replace, "Cancel goes back")
	testing.expect(t, m.licence_open, "and the dialog stays open")

	m.licence_replace = true
	ui.probe_advance(&h.p, 6, 1.0 / 60)
	ui.probe_key(&h.p, .Escape)
	ui.probe_advance(&h.p, 6, 1.0 / 60)
	testing.expect(t, !m.licence_replace, "Escape goes back too")
	testing.expect(t, m.licence_open, "without closing the dialog")
}

// A licence that stopped covering this build offers Renew, and its date is a
// warning in the window's own date words; the order carries its label.
@(test)
a_licence_that_stopped_covering_the_build_offers_renewal :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	licence_headless(
		&m,
		&h,
		{1000, 700},
		query.Licence_Result {
			licensed = true,
			unlocked = true,
			licensee = "Ada",
			tier = "Pro",
			order = "ord_7",
			issued = "2026-10-19T12:00:00Z",
			paid_through = "2026-10-19T00:00:00Z",
			release_at = "2027-01-01T00:00:00Z",
			build_covered = false,
		},
	)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	testing.expect(t, ui.probe_click_top(&h.p, "Get updates"))
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_opened_url(&h.p), UPDATES_URL)
	testing.expect(t, ui.probe_tagged(&h.p, msg.trf(current(), .Licence_Details, "Pro", "ord_7", "19 Oct 2026")))
}

// A failed renewal says that Pro is off until it renews.
@(test)
a_failed_renewal_says_pro_is_off :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	licence_headless(&m, &h, {1000, 700}, query.Licence_Result{unlocked = false, renewal = "Check the connection."})
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	testing.expect(
		t,
		ui.probe_tagged(&h.p, "Your licence could not be renewed, so Pro is off until it renews. Check the connection."),
	)
}

// A locked PDF keeps its choice: the segment wears a lock, the Primary reads
// Get Pro, and it opens the licence dialog saying why. A locked menu marks
// Monitoring as Pro.
@(test)
a_locked_report_format_is_marked_and_leads_to_pro :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	licence_headless(&m, &h, {1000, 700}, query.Licence_Result{unlocked = false, trial_begun = true})
	defer model_destroy(&m)
	defer render.headless_destroy(&h)
	m.licence_open = false
	ui.probe_advance(&h.p, 4, 1.0 / 60)

	ui.probe_frame(&h.p)
	testing.expect(t, ui.probe_click(&h.p, "Menu"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	said := ui.probe_semantics(&h.p, context.temp_allocator)
	testing.expectf(t, strings.contains(said, "Monitoring " + PRO_CUE), "a locked menu marks Monitoring as Pro: %s", said)
	m.settings_open = false
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	m.export_format = .Pdf
	m.export_open = true
	ui.probe_advance(&h.p, 6, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Get Pro…"))
	testing.expect(t, ui.probe_click_top(&h.p, "Get Pro…"))
	ui.probe_advance(&h.p, 6, 1.0 / 60)
	testing.expect(t, m.licence_open, "it opens the licence")
	testing.expect(t, !m.export_open)
	testing.expect_value(t, m.export_format, command.Export_Format.Pdf)
	why, ok := m.licence_why.?
	testing.expect(t, ok && why == .Reports_Locked)
}
