package leita_view

import "core:strings"
import "core:testing"

import "jm:i18n"
import "jm:ui"
import "jm:ui/ops"

import "../msg"
import "../query"

// At the smallest window, 480 by 360, no dialog scrolls: its static controls
// and text fit above its footer. A variable list (Activity, Delete, the
// licences) may scroll inside the dialog, with the static parts outside it.

MIN_WINDOW :: ops.Size{480, 360}

@(private = "file")
Fit_State :: struct {
	name:   string,
	open:   proc(m: ^Model),
	answer: proc(r: ^Narrow_Rig), // what the host says, once the dialog is open
}

@(private = "file")
UNCOVERED :: query.Licence_Result {
	licensed      = true,
	licensee      = "Ada Lovelace",
	tier          = "Professional",
	order         = "ord_7",
	issued        = "2026-10-19T12:00:00Z",
	paid_through  = "2027-10-19T00:00:00Z",
	release_at    = "2028-01-01T00:00:00Z",
	build_covered = false,
}

@(private = "file")
LONG_NAMED :: Target {
	node      = 5,
	name      = "node_modules",
	directory = true,
	path      = "/home/jfm/Source/Work/projects/client-12/build/cache/web/node_modules",
	bytes     = 1_800_000_000,
}

// Each dialog in its most content-heavy static state.
@(private = "file")
fit_states := [?]Fit_State {
	{"About", proc(m: ^Model) {m.about_open = true}, nil},
	{"Updates idle", proc(m: ^Model) {m.updates_open = true}, nil},
	// A release the licence does not cover, an installer that owns the copy, and
	// a setting that could not be saved: every line Updates can stack.
	{"Updates heavy", proc(m: ^Model) {m.updates_open = true}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Update{}, query.Update_Result{state = .Available, latest = "v2.0.0", page = "https://example.com/r", coverage = .Later, guidance = .Package, paid_through = "2027-10-19T00:00:00Z", released = "2028-01-01T00:00:00Z"})
			ui.probe_deliver(&r.h.p, query.Settings{}, query.Settings_Result{automatic_checks_unsaved = true})
		}},
	{"Export", proc(m: ^Model) {m.export_open = true}, nil},
	{"Export locked", proc(m: ^Model) {m.export_open = true}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false})
		}},
	{"Rename", proc(m: ^Model) {aim(m, LONG_NAMED); m.rename_open = true}, nil},
	{"Trash", proc(m: ^Model) {aim(m, LONG_NAMED); m.trash_open = true}, nil},
	{"Licence trial", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{trial_left = 30, unlocked = true})
		}},
	{"Licence ended", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false})
		}},
	{"Licence licensed", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{licensed = true, unlocked = true, licensee = "Ada Lovelace", tier = "Professional", order = "ord_7", issued = "2026-10-19T12:00:00Z", paid_through = "2027-10-19T00:00:00Z", release_at = "2026-10-01T00:00:00Z", build_covered = true})
		}},
	{"Licence licensed past the build", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, UNCOVERED)
		}},
	// Pro off after a trial, a paid feature that sent the person here, a key that
	// was refused, and a renewal that failed.
	{"Licence ended with a refused key", proc(m: ^Model) {licence_show(m, .Reports_Locked); m.licence_answered = true}, proc(r: ^Narrow_Rig) {
			ui.text_set(&r.m.licence_text, "FIXTURE-KEY")
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false, offered = 1, problem = "Leita could not reach the licence server. Check the connection, or open the licence file from your receipt instead."})
		}},
	{"Licence renewal failed", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false, renewal = "the licence server could not be reached"})
		}},
}

// FOOTER_WRAPS is the one state a long language cannot fit in 480px: Updates'
// three footer buttons wrap onto two rows in French and Spanish, and the
// second row is the body's.
@(private = "file")
FOOTER_WRAPS :: "Updates heavy"

// fit_open opens state in a rig at size and lets the dialog settle.
@(private = "file")
fit_open :: proc(r: ^Narrow_Rig, s: Fit_State, size: ops.Size, locale: i18n.Locale) {
	narrow_rig_open(r, size)
	set_language(&r.m, locale)
	s.open(&r.m)
	ui.probe_advance(&r.h.p, 2, 1.0 / 60)
	ui.probe_deliver(&r.h.p, query.Record{}, query.Record_Result{kept = true, actions = r.actions})
	if s.answer != nil {
		s.answer(r)
	}

	ui.probe_advance(&r.h.p, 20, 1.0 / 60)
}

// moved_by_wheel is whether a turn of the wheel at pos moves any tagged thing in
// the window: names, in the frame's order, copied since the frame's arena is
// recycled. The caret blinks untagged, so a still window reads as still.
@(private = "file")
moved_by_wheel :: proc(r: ^Narrow_Rig, pos: ops.Point) -> bool {
	p := &r.h.p
	names := make([]string, len(ui.probe_names(p)), context.temp_allocator)
	for n, i in ui.probe_names(p) {
		names[i] = strings.clone(n, context.temp_allocator)
	}

	before := make([]ops.Rect, len(names), context.temp_allocator)
	for n, i in names {
		before[i] = ui.probe_bounds(p, n)
	}

	ui.probe_scroll_at(p, pos, 300)
	ui.probe_advance(p, 15, 1.0 / 60)

	for n, i in names {
		if before[i] != ui.probe_bounds(p, n) {
			return true
		}
	}
	return false
}

// The body's padding is on the body and on nothing in it: a wheel there scrolls
// the body when it can, and the list in it never.
@(private = "file")
BODY_PADDING :: ops.Point{6, 180}

@(test)
no_dialog_scrolls_in_the_smallest_window :: proc(t: ^testing.T) {
	for s in fit_states {
		r: Narrow_Rig
		fit_open(&r, s, MIN_WINDOW, .English)
		defer narrow_rig_close(&r)

		testing.expectf(t, !moved_by_wheel(&r, BODY_PADDING), "%s scrolls at %v", s.name, MIN_WINDOW)
	}
}

// A longer language fills a line sooner; every language still fits.
@(test)
no_dialog_scrolls_in_the_smallest_window_in_any_language :: proc(t: ^testing.T) {
	for locale in msg.OFFERED {
		for s in fit_states {
			if s.name == FOOTER_WRAPS && locale != .English {
				continue
			}
			r: Narrow_Rig
			fit_open(&r, s, MIN_WINDOW, locale)
			defer narrow_rig_close(&r)

			testing.expectf(t, !moved_by_wheel(&r, BODY_PADDING), "%s scrolls in %v", s.name, locale)
		}
	}
}

// A static part sits outside the list that scrolls: the wheel moves the list's
// rows and leaves the warning, the intro and the footer where they are.
@(private = "file")
Pinned_Part :: struct {
	name:   string,
	open:   proc(m: ^Model),
	static: string, // a tag that stays put
	row:    string, // a tag in the list that goes
	foot:   string, // a tag in the footer that stays
}

@(test)
lists_scroll_under_static_text_that_stays :: proc(t: ^testing.T) {
	cases := [?]Pinned_Part {
		{"Delete", proc(m: ^Model) {m.clean_open = true}, "Deleted permanently, not moved to the Trash. Each comes back when it is next built, installed or run.", "/top/g1/project0/node_modules", "Cancel"},
		{"Licences", proc(m: ^Model) {m.notices_open = true}, "Leita is built on these components, each under its own licence.", "AccessKit", "Close"},
	}
	for c in cases {
		r: Narrow_Rig
		narrow_rig_open(&r, MIN_WINDOW)
		defer narrow_rig_close(&r)

		p := &r.h.p
		c.open(&r.m)
		ui.probe_advance(p, 20, 1.0 / 60)
		static, _ := last_tag(p, c.static)
		row, _ := last_tag(p, c.row)
		foot := ui.probe_bounds(p, c.foot)
		if !testing.expectf(t, static.h > 0 && row.h > 0 && foot.h > 0, "%s: the text, a row and the footer are drawn: %v, %v, %v", c.name, static, row, foot) {
			continue
		}
		testing.expectf(t, static.y + static.h <= row.y, "%s: the text %v is over the list at %v", c.name, static, row)
		ui.probe_scroll_at(p, {MIN_WINDOW.x / 2, MIN_WINDOW.y / 2}, 300)
		ui.probe_advance(p, 15, 1.0 / 60)
		now_static, _ := last_tag(p, c.static)
		now_row, _ := last_tag(p, c.row)
		now_foot := ui.probe_bounds(p, c.foot)
		testing.expectf(t, now_static == static, "%s: the text moved with the list", c.name)
		testing.expectf(t, now_foot == foot, "%s: the footer moved", c.name)
		testing.expectf(t, now_row.y != row.y, "%s: the list did not scroll", c.name)
	}
}

// Activity is a list and nothing else: its rows scroll, its header and footer do not.
@(test)
activity_scrolls_between_its_header_and_footer :: proc(t: ^testing.T) {
	r: Narrow_Rig
	narrow_rig_open(&r, MIN_WINDOW)
	defer narrow_rig_close(&r)

	p := &r.h.p
	r.m.record_open = true
	ui.probe_advance(p, 2, 1.0 / 60)
	ui.probe_deliver(p, query.Record{}, query.Record_Result{kept = true, actions = r.actions})
	ui.probe_advance(p, 20, 1.0 / 60)
	title, close := ui.probe_bounds(p, "Activity"), ui.probe_bounds(p, "Close")
	row := ui.probe_bounds(p, "/top/p0")
	if !testing.expectf(t, row.h > 0 && title.h > 0 && close.h > 0, "a row, the title and Close are drawn: %v, %v, %v", row, title, close) {return}
	ui.probe_scroll_at(p, {MIN_WINDOW.x / 2, MIN_WINDOW.y / 2}, 300)
	ui.probe_advance(p, 15, 1.0 / 60)
	testing.expect(t, ui.probe_bounds(p, "Activity") == title && ui.probe_bounds(p, "Close") == close, "the header and the footer stay")
	testing.expect(t, ui.probe_bounds(p, "/top/p0").y != row.y, "the rows scroll")
}
