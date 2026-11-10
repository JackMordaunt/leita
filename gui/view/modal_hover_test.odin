package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../query"

// While a menu or a modal dialog is open, nothing under it answers the
// pointer: no hover, no tooltip, no cursor, and nothing a press could reach.
// A directory's size says why it is charged in a tooltip, which the contents
// panel shows after the pointer rests on it; the settings menu and the dialogs
// are drawn over that panel, and the tooltip came through them.

Hover_Rig :: struct {
	m: Model,
	h: render.Headless,
}

hover_open :: proc(r: ^Hover_Rig) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	fonts := []ops.Font_Ref{{0, ui.default_font(), 400}, {1, ui.default_font(), 500}, {2, ui.default_font(), 600}, {3, ui.default_font(), 400}}
	render.headless_init(&r.h, view, &r.m, {1000, 700}, fonts)

	p := &r.h.p
	ui.probe_deliver(p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
	ui.probe_deliver(
		p,
		query.Rings{generation = 1, dir = query.ROOT},
		query.Rings_Result{generation = 1, dir = 1, crumbs = {{1, "/top"}}, bytes = 50, was = -1},
	)
	entries := []query.Entry {
		{node = 2, name = "docs", bytes = 40, directory = true, was = -1},
		{node = 3, name = "readme", bytes = 10, was = -1},
	}
	ui.probe_deliver(
		p,
		query.Listing{generation = 1, dir = query.ROOT},
		query.Listing_Result{generation = 1, dir = 1, crumbs = {{1, "/top"}}, bytes = 50, was = -1, entries = entries},
	)
	ui.probe_advance(p, 2, 1.0 / 60)

	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = true, trial_left = 30})
	ui.probe_advance(p, 6, 1.0 / 60)
}

hover_close :: proc(r: ^Hover_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

// Under the menu or dialog, the pointer rests on `name` for a second, which is
// past every tooltip delay.
@(private = "file")
rest_on :: proc(r: ^Hover_Rig, name: string) -> (area: ops.Area_Id, ok: bool) {
	p := &r.h.p
	c, found := ui.probe_center(p, name)
	if !found {
		return 0, false
	}
	h, _ := ui.probe_find(p, name)
	ui.probe_move(p, c.x, c.y)
	ui.probe_advance(p, 90, 1.0 / 60)
	return h.area, true
}

@(private = "file")
nothing_answers :: proc(t: ^testing.T, r: ^Hover_Rig, name, what: string) {
	p := &r.h.p
	area, ok := rest_on(r, name)
	if !testing.expectf(t, ok, "%s: %q is drawn", what, name) {
		return
	}
	testing.expectf(t, p.router.hover != area, "%s: %q is hovered through it", what, name)
	// The menu's or dialog's own controls may watch the pointer; the page's, on
	// layer 0, may not.

	for o in p.router.observed {
		testing.expectf(t, o.layer != 0, "%s: %q has a tooltip watcher of the page under the pointer", what, name)
	}

	testing.expectf(t, !ui.probe_tagged(p, tr(.Reclaim_Info)), "%s: %q shows its tooltip through it", what, name)
}

@(test)
the_contents_panel_is_inert_under_the_open_settings_menu :: proc(t: ^testing.T) {
	r: Hover_Rig
	hover_open(&r)
	defer hover_close(&r)

	p := &r.h.p
	// Before the menu opens the same pointer does show the tooltip.
	_, ok := rest_on(&r, "About sizes")
	testing.expect(t, ok)
	testing.expect(t, ui.probe_tagged(p, tr(.Reclaim_Info)), "the tooltip shows with nothing open")
	ui.probe_move(p, 5, 600)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, tr(.Reclaim_Info)), "and goes with the pointer")

	testing.expect(t, ui.probe_click(p, "Menu"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, r.m.settings_open)
	// Under the menu's rectangle, and beside it.
	nothing_answers(t, &r, "About sizes", "menu")
	nothing_answers(t, &r, "docs", "menu")
	nothing_answers(t, &r, "readme", "menu")
}

@(test)
the_charts_and_toolbar_are_inert_under_the_open_settings_menu :: proc(t: ^testing.T) {
	r: Hover_Rig
	hover_open(&r)
	defer hover_close(&r)

	p := &r.h.p
	testing.expect(t, ui.probe_click(p, "Menu"))
	ui.probe_advance(p, 10, 1.0 / 60)
	nothing_answers(t, &r, "Treemap", "menu")
	nothing_answers(t, &r, "Folder", "menu")
	nothing_answers(t, &r, "Sunburst chart", "menu")
	c, _ := ui.probe_center(p, "Sunburst chart")
	ui.probe_move(p, c.x + 60, c.y + 60)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect_value(t, r.m.inside, false)
}

@(private = "file")
dialogs := [?]struct {
	name: string,
	open: proc(m: ^Model),
}{
	{"Licence", proc(m: ^Model) {licence_show(m)}},
	{"About", proc(m: ^Model) {m.about_open = true}},
	{"Monitoring", proc(m: ^Model) {monitor_show(m, &query.Progress_Result{})}},
}

@(test)
the_contents_panel_is_inert_under_a_modal_dialog :: proc(t: ^testing.T) {
	for d in dialogs {
		r: Hover_Rig
		hover_open(&r)
		defer hover_close(&r)

		p := &r.h.p
		d.open(&r.m)
		ui.probe_advance(p, 2, 1.0 / 60)
		ui.probe_deliver(p, query.Monitor{}, query.Monitor_Result{on = false, scheduler = "systemd"})
		ui.probe_advance(p, 10, 1.0 / 60)
		testing.expectf(t, strings.contains(ui.probe_semantics(p, context.temp_allocator), "dialog"), "%s is open", d.name)
		nothing_answers(t, &r, "About sizes", d.name)
		nothing_answers(t, &r, "docs", d.name)
		nothing_answers(t, &r, "Treemap", d.name)
		nothing_answers(t, &r, "Menu", d.name)
	}
}
