package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../query"

// Buying or activating must work before there has been a first scan.
@(test)
the_first_run_can_open_the_licence_from_the_menu :: proc(t: ^testing.T) {
	m: Model
	model_init(&m, "")
	m.settings_read = true
	defer model_destroy(&m)
	h: render.Headless
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&h, view, &m, {1000, 700}, fonts)
	defer render.headless_destroy(&h)
	p := &h.p
	ui.probe_deliver(p, query.Progress{}, query.Progress_Result{})
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = true, trial_left = 30})
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, choose(p, &m, "Licence"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, m.licence_open)
	testing.expect(
		t,
		ui.probe_tagged(p, "Licence to add"),
		"the first-run window draws the dialog",
	)
	testing.expect_value(t, ui.probe_focus_name(p), "Licence to add")
}

// Refresh is deliberately requested, requires a saved receipt key, and a
// failed exchange leaves the existing rights, retry action and draft intact.
@(test)
a_saved_key_can_be_refreshed_without_retyping :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	r := query.Licence_Result {
		licensed      = true,
		unlocked      = true,
		licensee      = "Ada",
		build_covered = true,
	}
	licence_headless(&m, &h, {1000, 700}, r)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)
	p := &h.p
	testing.expect(t, !ui.probe_tagged(p, "Refresh licence"), "an offline file has no receipt key")
	r.can_refresh = true
	ui.probe_deliver(p, query.Licence{}, r)
	ui.probe_advance(p, 4, 1.0 / 60)
	ui.text_set(&m.licence_text, "keep this draft")
	testing.expect(t, ui.probe_click_top(p, "Refresh licence"))
	c, ok := sent(p, command.Add_Licence).?
	testing.expect(t, ok && c.refresh, "only the explicit click requests the saved key exchange")
	testing.expect(t, m.licence_waiting != nil)
	r.activating = true
	ui.probe_deliver(p, query.Licence{}, r)
	ui.probe_advance(p, 4, 1.0 / 60)
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, `button "Refresh licence"`) && strings.contains(said, "disabled"), said)
	r.activating = false
	r.offered += 1
	r.problem = "Check the connection, or open the licence file from your receipt instead."
	ui.probe_deliver(p, query.Licence{}, r)
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, r.problem), "the failure says how to recover")
	testing.expect(
		t,
		ui.probe_tagged(p, "Licensed to Ada"),
		"the existing licence remains visible",
	)
	testing.expect(t, ui.probe_tagged(p, "Refresh licence"), "retry stays available")
	testing.expect(t, !m.licence_replace)
	testing.expect_value(t, ui.text_string(&m.licence_text), "keep this draft")
}
