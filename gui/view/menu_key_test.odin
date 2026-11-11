package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/render"

// F10 opens the Menu from anywhere, with the keyboard on its first item, and
// the Menu button's tooltip says so.
@(test)
f10_opens_the_menu_on_its_first_item :: proc(t: ^testing.T) {
	h: render.Headless
	m: Model
	marker_open(&h, &m, {1100, 800})
	defer {
		render.headless_destroy(&h)
		model_destroy(&m)
	}

	p := &h.p
	marker_land(p)
	testing.expect(t, !m.settings_open)

	ui.probe_key(p, .F10)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, m.settings_open, "F10 opens the Menu")
	said := ui.probe_semantics(p, context.temp_allocator)
	first := strings.index(said, `menu item "`)
	testing.expectf(t, first >= 0, "the menu is drawn:\n%s", said)
	line := said[max(first, 0):]
	line = line[:max(strings.index(line, "\n"), 0)]
	testing.expectf(t, strings.contains(line, "focused"), "focus is on the first item, %q:\n%s", line, said)
}

@(test)
the_menu_buttons_tooltip_says_its_key :: proc(t: ^testing.T) {
	h: render.Headless
	m: Model
	marker_open(&h, &m, {1100, 800})
	defer {
		render.headless_destroy(&h)
		model_destroy(&m)
	}

	p := &h.p
	marker_land(p)
	c, ok := ui.probe_center(p, "Menu")
	testing.expect(t, ok, "the button is drawn")
	ui.probe_move(p, c.x, c.y)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Menu (F10)"), "the tooltip names the key")
}
