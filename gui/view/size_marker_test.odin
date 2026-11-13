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

@(private)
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

@(private)
marker_entries :: proc() -> []query.Entry {
	@(static) entries := [?]query.Entry {
		{node = 2, name = "movie.mkv", bytes = 4_000_000, was = -1, logical = 4_200_000, logical_known = true},
		{node = 3, name = "plain.txt", bytes = 12_000, was = -1, logical = 12_000, logical_known = true, frees = 12_000, frees_known = true},
		{node = 4, name = "shared.bin", bytes = 3_000_000, was = -1, logical = 3_000_000, logical_known = true, frees = 1_000_000, frees_known = true},
	}
	return entries[:]
}

// marker_land delivers the listing the marker tests read.
@(private)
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

// marker_of is the rect of the size marker of the row named row, and whether
// one is drawn.
@(private = "file")
marker_of :: proc(p: ^ui.Probe, row: string) -> (r: ops.Rect, ok: bool) {
	name := strings.concatenate({MARKER_TAG, row}, context.temp_allocator)
	if !ui.probe_tagged(p, name) {
		return {}, false
	}
	return ui.probe_bounds(p, name), true
}

// described_by is the description the row button named row says, "" for none.
@(private = "file")
described_by :: proc(p: ^ui.Probe, row: string) -> string {
	for n in ui.probe_current(p).nodes {
		if n.semantics.role == .Button && n.semantics.label == row {
			return n.semantics.description
		}
	}
	return ""
}

// A row says one number. A size that differs from the length, or from what
// deleting frees, gets a marker whose tooltip carries the sentences the row
// used to print, and a reader reaches them as its name; a size that agrees
// gets none. The sentences are the row button's description, so a keyboard or
// screen reader user hears them without a stop of its own.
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
	_, unknown := marker_of(p, "movie.mkv")
	_, shared := marker_of(p, "shared.bin")
	_, plain := marker_of(p, "plain.txt")
	testing.expect(t, unknown, "an unknown frees has a marker")
	testing.expect(t, shared, "a frees that differs has a marker")
	testing.expect(t, !plain, "a size that agrees has none") // plain.txt agrees on every size
	testing.expect_value(t, described_by(p, "movie.mkv"), UNKNOWN_NOTE)
	testing.expect_value(t, described_by(p, "shared.bin"), SHARED_NOTE)
	testing.expect_value(t, described_by(p, "plain.txt"), "")
	for n in ui.probe_current(p).nodes {
		testing.expect(t, n.semantics.role != .Image, "the marker is no node of its own")
	}

	r, _ := marker_of(p, "movie.mkv")
	ui.probe_move(p, r.x + r.w / 2, r.y + r.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, UNKNOWN_NOTE), "hovering the marker shows the tooltip")

	ui.probe_move(p, 5, 5)
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, UNKNOWN_NOTE), "leaving it hides the tooltip")
}

// The marker's glyph is 12px, but its reach is 24px: the pointer finds it from
// a few pixels off. Tab skips it: a row is one stop, not two.
@(test)
the_size_marker_has_a_24px_reach_and_no_keyboard_stop :: proc(t: ^testing.T) {
	h: render.Headless
	m: Model
	marker_open(&h, &m, {1100, 800})
	defer {
		render.headless_destroy(&h)
		model_destroy(&m)
	}
	p := &h.p
	marker_land(p)
	r, ok := marker_of(p, "movie.mkv")
	testing.expect(t, ok, "the marker is drawn")
	size := ui.probe_bounds(p, "4.0 MB")
	testing.expect(t, size.w > 0, "the adjacent size is drawn")
	testing.expectf(t, r.x >= size.x + size.w + 4, "marker hover box %v overlaps size %v", r, size)
	// The box is 24px about the 12px glyph.
	testing.expect(t, r.w == MARKER_HIT, "the reach is 24px")
	// 10px right of its centre is outside the glyph and inside the 24px box.
	ui.probe_move(p, r.x + r.w / 2 + 10, r.y + r.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, UNKNOWN_NOTE), "the box around the glyph shows the tooltip")
	ui.probe_move(p, 5, 5)
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, UNKNOWN_NOTE))

	marker := strings.concatenate({MARKER_TAG, "movie.mkv"}, context.temp_allocator)
	for _ in 0 ..< 80 {
		ui.probe_key(p, .Tab)
		ui.probe_advance(p, 2, 1.0 / 60)
		testing.expect(t, ui.probe_focus_name(p) != marker, "Tab landed on a size marker")
	}
}

@(test)
the_contents_warning_opens_issues_without_opening_the_folder :: proc(t: ^testing.T) {
	h: render.Headless
	m: Model
	marker_open(&h, &m, {1100, 800})
	defer {
		render.headless_destroy(&h)
		model_destroy(&m)
	}
	p := &h.p
	ui.probe_deliver(p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top", unread = 1})
	ui.probe_deliver(p, query.Listing{generation = 1, dir = query.ROOT}, query.Listing_Result{
		generation = 1,
		dir = query.ROOT,
		crumbs = []query.Crumb{{query.ROOT, "/top"}},
		entries = []query.Entry{{node = 2, name = "locked", directory = true, incomplete = true}},
	})
	ui.probe_advance(p, 5, 1.0 / 60)
	dir := m.dir
	testing.expect(t, ui.probe_click(p, MARKER_TAG + "locked"))
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, m.status_open)
	testing.expect_value(t, m.dir, dir)
	ui.probe_deliver(p, query.Unread_Folders{generation = 1}, query.Unread_Folders_Result{
		generation = 1,
		paths = []string{"/top/locked"},
		reasons = []query.Unread_Reason{.Permission},
	})
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Issues"))
	testing.expect(t, ui.probe_tagged(p, "locked"))
	testing.expect(t, ui.probe_tagged(p, "Permission denied"))
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, !m.status_open)
}
