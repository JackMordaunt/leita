package journeys_gui

import "core:fmt"
import "core:strings"
import "core:testing"

import "jm:ui"

import "../../version"

// Story: a keyboard user goes through the settings menu. Each dialog opens with
// the keyboard in it, says what it is for, and closes on Escape with the focus
// given back to the menu. Updates and About say the build, the licence dialog
// what Pro adds; the language chosen is the window's at once.
@(test)
every_dialog_opens_says_what_it_is_and_closes :: proc(t: ^testing.T) {
	budget(t, 120)
	w: Window
	open(&w, t, "dialogs", 0)
	defer close(&w)

	testing.expect(t, settle(&w, "Done"))

	Dialog :: struct {
		item, title, says, focused: string,
	}
	dialogs := []Dialog {
		{
			"Updates",
			fmt.tprintf(`dialog "Updates" desc "Version %s" modal`, version.VERSION),
			`button "Check now"`,
			`button "Close" focused`,
		},
		{"About Leita", `dialog "About Leita" modal`, `text "Version `, `button "Close" focused`},
		{
			"Licence",
			`dialog "Licence" modal`,
			`text "Pro adds scan comparison, scheduled scans and PDF & HTML reports."`,
			`text field "Licence to add" focused`,
		},
		{
			"Monitoring",
			`dialog "Monitoring" modal`,
			`text "No place is watched yet."`,
			`text field "Place to watch" value "/Users/alex" focused`,
		},
		{
			"Activity",
			`dialog "Activity" modal`,
			`text "Nothing has been deleted, moved to the Trash or renamed yet.`,
			`button "Close" focused`,
		},
	}
	for d in dialogs {
		testing.expect(t, click(&w, "Menu"))
		frames(&w, 10)
		testing.expectf(t, click_top(&w, d.item), "the menu offers %s:\n%s", d.item, show(&w))
		frames(&w, 20)
		testing.expectf(
			t,
			settle_said(&w, d.title, seconds = 10) && settle_said(&w, d.says, seconds = 10),
			"%s opened and says %s:\n%s",
			d.item,
			d.says,
			show(&w),
		)
		// The keyboard is given to the dialog once it has opened, a frame or
		// more after it is first drawn: to the field a dialog asks for first,
		// otherwise to its Close.
		testing.expectf(
			t,
			settle_said(&w, d.focused, seconds = 10),
			"%s holds the keyboard:\n%s",
			d.item,
			show(&w),
		)
		keep(&w, d.item)
		ui.probe_key(&w.p, .Escape)
		frames(&w, 20)
		testing.expectf(
			t,
			!strings.contains(said(&w), d.title),
			"Escape closed %s:\n%s",
			d.item,
			show(&w),
		)
		testing.expectf(
			t,
			strings.contains(said(&w), `button "Menu" expandable focused`),
			"the keyboard is back on the menu %s came from:\n%s",
			d.item,
			show(&w),
		)
	}

	// Deutsch, chosen in the menu, is the window's language the next frame.
	testing.expect(t, click(&w, "Menu"))
	frames(&w, 10)
	testing.expect(t, click_top(&w, "Language"))
	frames(&w, 20)
	testing.expect(t, ui.probe_tagged(&w.p, "日本語"), "each language by its own name")
	testing.expect(t, click_top(&w, "Deutsch"))
	frames(&w, 4)
	testing.expectf(t, settle(&w, "Fertig"), "the window speaks German:\n%s", show(&w))
	keep(&w, "deutsch")
}
