package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../query"

// Tooltips, shortcuts and small affordances: what a hover says, and where.

@(private = "file")
Tip_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
tip_open :: proc(r: ^Tip_Rig, size: ops.Size = {1100, 800}) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, size, fonts)
	p := &r.h.p
	ui.probe_deliver(p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
	ui.probe_deliver(
		p,
		query.Rings{generation = 1, dir = query.ROOT},
		query.Rings_Result{generation = 1, dir = 1, crumbs = {{1, "/top"}}, bytes = 100, was = -1},
	)
	ui.probe_advance(p, 30, 1.0 / 60)
}

@(private = "file")
tip_close :: proc(r: ^Tip_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

@(private = "file")
tip_count :: proc(p: ^ui.Probe, label: string) -> (n: int) {
	for node in ui.probe_current(p).nodes {
		if node.semantics.role == .Tooltip && node.semantics.label == label {
			n += 1
		}
	}
	return
}

@(private = "file")
LONG_NAME :: "a_very_long_file_name_that_cannot_possibly_fit_in_the_names_column_of_the_contents_list_whatever_the_window.txt"

// A name's tooltip says the whole of a name the button cuts, and nothing for one
// that fits: it would only cover the row under it.
@(test)
a_name_has_a_tooltip_only_when_it_is_cut :: proc(t: ^testing.T) {
	r: Tip_Rig
	tip_open(&r)
	defer tip_close(&r)

	p := &r.h.p
	entries := []query.Entry {
		{node = 2, name = "short.txt", bytes = 2_000, was = -1},
		{node = 3, name = LONG_NAME, bytes = 1_000, was = -1},
	}
	ui.probe_deliver(
		p,
		query.Listing{generation = 1, dir = query.ROOT},
		query.Listing_Result{generation = 1, dir = 1, crumbs = {{1, "/top"}}, bytes = 3_000, was = -1, entries = entries},
	)
	ui.probe_advance(p, 10, 1.0 / 60)
	for name, cut in ([2]string{"short.txt", LONG_NAME}) {
		b := ui.probe_bounds(p, name)
		if !testing.expectf(t, b.w > 0, "%q is drawn", name) {
			continue
		}
		ui.probe_move(p, b.x + 20, b.y + b.h / 2)
		ui.probe_advance(p, 30, 1.0 / 60)
		testing.expect_value(t, tip_count(p, name), 1 if cut == 1 else 0)
		ui.probe_move(p, 5, 790)
		ui.probe_advance(p, 5, 1.0 / 60)
	}
}

// The menu lists the shortcuts of Search and the location, so they are found
// without being guessed.
@(test)
the_menu_lists_the_search_and_location_shortcuts :: proc(t: ^testing.T) {
	r: Tip_Rig
	tip_open(&r)
	defer tip_close(&r)

	p := &r.h.p
	testing.expect(t, ui.probe_bounds(p, "Menu").w > 0, "the gear is called Menu")
	testing.expect(t, ui.probe_click(p, "Menu"))
	ui.probe_advance(p, 10, 1.0 / 60)
	when ODIN_OS != .Darwin {
		said := ui.probe_semantics(p, context.temp_allocator)
		testing.expect(t, strings.contains(said, "Ctrl+F"), said)
		testing.expect(t, strings.contains(said, "Ctrl+L"), said)
	}
	testing.expect(t, ui.probe_click_top(p, "Search"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, r.m.searching, "the menu's Search opens the search")
}

// The icon-only buttons of the location bar say what they are, and the keys.
@(test)
the_location_bars_icons_have_tooltips :: proc(t: ^testing.T) {
	r: Tip_Rig
	tip_open(&r)
	defer tip_close(&r)

	p := &r.h.p
	for name in ([2]string{"Search", "Choose a folder to scan"}) {
		b := ui.probe_bounds(p, name)
		testing.expectf(t, b.w > 0, "%q is drawn", name)
		ui.probe_move(p, b.x + b.w / 2, b.y + b.h / 2)
		ui.probe_advance(p, 30, 1.0 / 60)
		said := ui.probe_semantics(p, context.temp_allocator)
		testing.expectf(t, strings.contains(said, "tooltip \""), "%q: %s", name, said)
		ui.probe_move(p, 5, 790)
		ui.probe_advance(p, 5, 1.0 / 60)
	}
}

// The first Tab of the window goes to the first step of the location trail, not
// into the chart, so the trail's focus ring (location.odin) is the first a
// keyboard user sees.
@(test)
the_first_tab_goes_to_the_bar :: proc(t: ^testing.T) {
	r: Tip_Rig
	tip_open(&r)
	defer tip_close(&r)

	p := &r.h.p
	ui.probe_key(p, .Tab)
	ui.probe_advance(p, 3, 1.0 / 60)
	said := ui.probe_focus_name(p)
	testing.expect(t, said != "Sunburst chart", "the chart is not the first stop")
	testing.expect_value(t, said, "/")
}

// A type chip is a filter and says so: its tooltip names what it shows.
@(test)
a_type_chip_says_what_it_filters :: proc(t: ^testing.T) {
	r: Tip_Rig
	tip_open(&r)
	defer tip_close(&r)

	r.m.colour = .Type
	p := &r.h.p
	ui.probe_advance(p, 10, 1.0 / 60)
	b := ui.probe_bounds(p, "Image")
	if !testing.expect(t, b.w > 0, "the Image chip is drawn") {
		return
	}
	ui.probe_move(p, b.x + b.w / 2, b.y + b.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect_value(t, tip_count(p, "Show only Image"), 1)
}

// The hub of a drilled chart points up, and its tooltip says where to.
@(test)
the_hub_of_a_drilled_chart_says_where_up_goes :: proc(t: ^testing.T) {
	r: Tip_Rig
	tip_open(&r)
	defer tip_close(&r)

	p := &r.h.p
	rings := query.Rings_Result {
		generation = 1,
		dir        = 2,
		crumbs     = {{1, "/top"}, {2, "sub"}},
		bytes      = 100,
		was        = -1,
	}
	ui.probe_deliver(p, query.Rings{generation = 1, dir = 2}, rings)
	r.m.dir = 2
	ui.probe_advance(p, 60, 1.0 / 60)
	chart := ui.probe_bounds(p, "Sunburst chart")
	b := burst_of(chart.w)
	ui.probe_move(p, chart.x + b.center.x, chart.y + b.center.y)
	ui.probe_advance(p, 40, 1.0 / 60)
	testing.expect_value(t, tip_count(p, "Up to top"), 1)
}

// The entry a context menu is open for stays lit while the pointer is on the
// menu, so the menu says what it acts on.
@(test)
a_context_menu_keeps_its_entry_lit :: proc(t: ^testing.T) {
	r: Tip_Rig
	tip_open(&r)
	defer tip_close(&r)

	p := &r.h.p
	entries := []query.Entry{{node = 2, name = "short.txt", bytes = 2_000, was = -1}}
	ui.probe_deliver(
		p,
		query.Listing{generation = 1, dir = query.ROOT},
		query.Listing_Result{generation = 1, dir = 1, crumbs = {{1, "/top"}}, bytes = 2_000, was = -1, entries = entries},
	)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_click(p, "short.txt", .Right))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, r.m.menu_open, "the menu is open")
	ui.probe_move(p, 5, 790)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect_value(t, r.m.row_hover.nodes[0], u32(2))
}
