package leita_view

import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../query"

// The location bar's two fields, closed from the keyboard, give the keyboard to
// the magnifier beside them. They used to leave it on the field that had gone,
// so it was nowhere a person could see or Tab on from: the gui fuzz suite's
// focus invariant found it after Ctrl+L, a path, Enter.

@(private = "file")
Bar_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
bar_open :: proc(r: ^Bar_Rig) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, {1000, 700}, fonts)
	p := &r.h.p
	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)
	ui.probe_deliver(
		p,
		query.Rings{generation = 1, dir = query.ROOT},
		query.Rings_Result{generation = 1, dir = 1, crumbs = {{1, "/top"}}, bytes = 100, was = -1},
	)
	run_bar_frames(p)
}

@(private = "file")
bar_close :: proc(r: ^Bar_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

// run_bar_frames lets a key land, the field close, and the focus asked for arrive.
@(private = "file")
run_bar_frames :: proc(p: ^ui.Probe) {
	for _ in 0 ..< 4 {
		ui.probe_frame(p)
	}
}

// drawn is whether the frame drew the area with the keyboard.
@(private = "file")
drawn :: proc(p: ^ui.Probe) -> bool {
	for h in ui.probe_current(p).hits {
		if h.area == p.router.focus {
			return true
		}
	}
	return false
}

@(test)
the_keyboard_comes_back_to_the_magnifier_when_a_bar_field_closes :: proc(t: ^testing.T) {
	r: Bar_Rig
	bar_open(&r)
	defer bar_close(&r)

	p := &r.h.p

	Close :: struct {
		what:   string,
		open:   ui.Key,
		typed:  string,
		closes: ui.Key,
	}
	closes := []Close {
		{"the location, Escape", .L, "", .Escape},
		{"the location, Enter", .L, "/top/src", .Enter},
		{"the search, Escape", .F, "main", .Escape},
	}
	for c in closes {
		ui.probe_key(p, c.open, {ui.SHORTCUT})
		run_bar_frames(p)
		testing.expectf(t, r.m.editing || r.m.searching, "%s opened", c.what)
		if c.typed != "" {
			ui.probe_type(p, c.typed)
		}
		ui.probe_key(p, c.closes)
		run_bar_frames(p)
		testing.expectf(t, !r.m.editing && !r.m.searching, "%s closed", c.what)
		testing.expectf(t, drawn(p), "%s left the keyboard on something drawn", c.what)
		testing.expectf(
			t,
			ui.probe_focus_name(p) == "Search",
			"%s gave the keyboard to the magnifier, not %q",
			c.what,
			ui.probe_focus_name(p),
		)
	}
}

@(test)
the_location_keeps_both_buttons_inside_while_editing :: proc(t: ^testing.T) {
	r: Bar_Rig
	bar_open(&r)
	defer bar_close(&r)
	p := &r.h.p

	inside :: proc(t: ^testing.T, p: ^ui.Probe) {
		bar := ui.probe_bounds(p, "Location")
		names := []string{tr(.Scan_Choose), "Search"}
		for name in names {
			button := ui.probe_bounds(p, name)
			testing.expectf(t, button.w > 0 && button.x >= bar.x &&
				button.x + button.w <= bar.x + bar.w && button.y >= bar.y &&
				button.y + button.h <= bar.y + bar.h,
				"%s at %v stays inside location %v", name, button, bar)
		}
	}
	inside(t, p)
	ui.probe_key(p, .L, {ui.SHORTCUT})
	run_bar_frames(p)
	testing.expect(t, r.m.editing)
	inside(t, p)
	ui.probe_type(p, "/a/long/path/that/needs/to/stay/clear/of/both/buttons")
	run_bar_frames(p)
	inside(t, p)
	testing.expect(t, ui.probe_click(p, tr(.Scan_Choose)))
	run_bar_frames(p)
	pick, picking := ui.probe_picking(p)
	testing.expect(t, picking)
	testing.expect_value(t, pick.kind, ui.Pick_Kind.Folder)
	testing.expect_value(t, pick.start, ui.text_string(&r.m.path))
	testing.expect(t, ui.probe_pick(p, ""))
	run_bar_frames(p)
	inside(t, p)
	testing.expect(t, ui.probe_click(p, "Search"))
	run_bar_frames(p)
	testing.expect(t, r.m.searching)
	testing.expect_value(t, ui.probe_focus_name(p), "Search")
	ui.probe_key(p, .Escape)
	run_bar_frames(p)
	inside(t, p)
}

@(test)
the_location_buttons_stay_fixed_when_the_bar_is_clicked :: proc(t: ^testing.T) {
	r: Bar_Rig
	bar_open(&r)
	defer bar_close(&r)
	p := &r.h.p
	names := []string{tr(.Scan_Choose), "Search"}
	before := [2]ops.Rect{ui.probe_bounds(p, names[0]), ui.probe_bounds(p, names[1])}
	check :: proc(t: ^testing.T, p: ^ui.Probe, names: []string, before: [2]ops.Rect) {
		for name, i in names {
			testing.expect_value(t, ui.probe_bounds(p, name), before[i])
		}
	}
	bar := ui.probe_bounds(p, "Location")
	ui.probe_click_at(p, {bar.x + bar.w / 2, bar.y + bar.h / 2})
	for _ in 0 ..< 4 {
		check(t, p, names, before)
		ui.probe_frame(p)
	}
	testing.expect(t, r.m.editing)
	ui.probe_key(p, .Escape)
	for _ in 0 ..< 4 {
		check(t, p, names, before)
		ui.probe_frame(p)
	}
	testing.expect(t, !r.m.editing)
	ui.probe_key(p, .L, {ui.SHORTCUT})
	run_bar_frames(p)
	check(t, p, names, before)
	ui.probe_click_at(p, {bar.x, bar.y + bar.h + 50})
	for _ in 0 ..< 4 {
		check(t, p, names, before)
		ui.probe_frame(p)
	}
	testing.expect(t, !r.m.editing)
}
