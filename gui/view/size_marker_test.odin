package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../query"

@(private = "file")
UNKNOWN_NOTE :: "4.2 MB of data. Deleting frees an unknown amount."

@(private = "file")
SHARED_NOTE :: "Deleting frees 1.0 MB."

@(private = "file")
marker_open :: proc(h: ^render.Headless, m: ^Model, size: ops.Size) {
	model_init(m, "/top")
	m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(h, view, m, size, fonts)
	ui.probe_deliver(
		&h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)
	ui.probe_frame(&h.p)
	ui.probe_advance(&h.p, 30, 1.0 / 60)
}

@(private = "file")
marker_entries :: proc() -> []query.Entry {
	@(static) entries := [?]query.Entry {
		{node = 2, name = "movie.mkv", bytes = 4_000_000, was = -1, logical = 4_200_000, logical_known = true},
		{node = 3, name = "plain.txt", bytes = 12_000, was = -1, logical = 12_000, logical_known = true, frees = 12_000, frees_known = true},
		{node = 4, name = "shared.bin", bytes = 3_000_000, was = -1, logical = 3_000_000, logical_known = true, frees = 1_000_000, frees_known = true},
	}
	return entries[:]
}

// marker_land delivers the listing the marker tests read.
@(private = "file")
marker_land :: proc(p: ^ui.Probe) {
	ui.probe_deliver(
		p,
		query.Listing{generation = 1, dir = query.ROOT},
		query.Listing_Result {
			generation = 1,
			dir = 1,
			crumbs = []query.Crumb{{1, "/top"}},
			bytes = 7_012_000,
			was = -1,
			entries = marker_entries(),
		},
	)
	ui.probe_frame(p)
	ui.probe_advance(p, 5, 1.0 / 60)
}

// marker_of is the rect of the size marker named label, and whether one is
// drawn.
@(private = "file")
marker_of :: proc(p: ^ui.Probe, label: string) -> (r: ops.Rect, ok: bool) {
	for n in ui.probe_current(p).nodes {
		if n.semantics.role == .Image && n.semantics.label == label {
			return n.rect, true
		}
	}
	return {}, false
}

// A row says one number. A size that differs from the length, or from what
// deleting frees, gets a marker whose tooltip carries the sentences the row
// used to print, and a reader reaches them as its name; a size that agrees
// gets none.
@(test)
a_size_that_differs_has_a_marker_whose_tooltip_says_why :: proc(t: ^testing.T) {
	h: render.Headless
	m: Model
	marker_open(&h, &m, {1100, 800})
	defer {
		render.headless_destroy(&h)
		model_destroy(&m)
	}

	p := &h.p
	marker_land(p)
	testing.expect(t, ui.probe_tagged(p, "movie.mkv"), "the listing landed")

	for s in ui.probe_names(p) {
		testing.expectf(t, !strings.contains(s, "Deleting frees"), "no caveat text on the row before a hover: %q", s)
		testing.expectf(t, !strings.contains(s, "Length"), "no caveat text on the row before a hover: %q", s)
	}
	_, unknown := marker_of(p, UNKNOWN_NOTE)
	_, shared := marker_of(p, SHARED_NOTE)
	testing.expect(t, unknown, "an unknown frees has a marker")
	testing.expect(t, shared, "a frees that differs has a marker")
	markers := 0
	for n in ui.probe_current(p).nodes {
		if n.semantics.role == .Image && strings.contains(n.semantics.label, "Deleting") {
			markers += 1
		}
	}
	testing.expect_value(t, markers, 2) // plain.txt agrees on every size

	r, _ := marker_of(p, UNKNOWN_NOTE)
	ui.probe_move(p, r.x + r.w / 2, r.y + r.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, UNKNOWN_NOTE), "hovering the marker shows the tooltip")

	ui.probe_move(p, 5, 5)
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, UNKNOWN_NOTE), "leaving it hides the tooltip")
}

// The marker's glyph is 12px, but its reach is 24px: the pointer finds it
// from a few pixels off, and Tab stops on it and shows the tooltip.
@(test)
the_size_marker_has_a_24px_reach_and_a_keyboard_stop :: proc(t: ^testing.T) {
	h: render.Headless
	m: Model
	marker_open(&h, &m, {1100, 800})
	defer {
		render.headless_destroy(&h)
		model_destroy(&m)
	}
	p := &h.p
	marker_land(p)
	r, ok := marker_of(p, UNKNOWN_NOTE)
	testing.expect(t, ok && r.w == SIZE_MARKER, "the glyph is 12px")
	// 10px right of its centre is outside the glyph and inside the 24px box.
	ui.probe_move(p, r.x + r.w / 2 + 10, r.y + r.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, UNKNOWN_NOTE), "the box around the glyph shows the tooltip")
	ui.probe_move(p, 5, 5)
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, UNKNOWN_NOTE))

	reached := false
	for _ in 0 ..< 60 {
		ui.probe_key(p, .Tab)
		ui.probe_advance(p, 2, 1.0 / 60)
		said := ui.probe_semantics(p, context.temp_allocator)
		at := strings.index(said, `"`+UNKNOWN_NOTE+`"`)
		if at >= 0 {
			line := said[at:]
			if nl := strings.index(line, "\n"); nl >= 0 {
				line = line[:nl]
			}
			if strings.contains(line, "focused") {
				reached = true
				break
			}
		}
	}
	testing.expect(t, reached, "Tab reaches the marker")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, UNKNOWN_NOTE), "and its tooltip shows")
}
