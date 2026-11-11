package leita_view

import "core:testing"

import "jm:ui"
import "jm:ui/render"

// The rows of Contents are one Tab stop, and the arrow keys walk them.

@(test)
arrows_walk_the_contents_rows :: proc(t: ^testing.T) {
	h: render.Headless
	m: Model
	marker_open(&h, &m, {1100, 800})
	defer {
		render.headless_destroy(&h)
		model_destroy(&m)
	}

	p := &h.p
	marker_land(p)

	first, _ := ui.probe_find(p, "movie.mkv")
	p.router.focus_next, p.router.focus_asked = first.area, true
	ui.probe_frame(p)
	testing.expect_value(t, ui.probe_focus_name(p), "movie.mkv")

	ui.probe_key(p, .Down)
	testing.expect_value(t, ui.probe_focus_name(p), "plain.txt")
	ui.probe_key(p, .Down)
	testing.expect_value(t, ui.probe_focus_name(p), "shared.bin")
	ui.probe_key(p, .Up)
	testing.expect_value(t, ui.probe_focus_name(p), "plain.txt")
	ui.probe_key(p, .End)
	testing.expect_value(t, ui.probe_focus_name(p), "shared.bin")
	ui.probe_key(p, .Home)
	testing.expect_value(t, ui.probe_focus_name(p), "movie.mkv")
}
