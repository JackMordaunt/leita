package leita_view

import "core:strings"
import "core:testing"

import "jm:i18n"
import "jm:ui"
import "jm:ui/ops"
import "jm:ui/primer"
import "jm:ui/render"

import "../command"
import "../query"

// choose opens the settings menu, unless it is open, and chooses item in it.
@(private)
choose :: proc(p: ^ui.Probe, m: ^Model, item: string) -> bool {
	if !m.settings_open {
		ui.probe_frame(p)
		if !ui.probe_click(p, "Menu") {
			return false
		}
		ui.probe_advance(p, 10, 1.0 / 60)
	}
	return ui.probe_click_top(p, item)
}

// reopen opens the settings menu, unless it is open.
@(private = "file")
reopen :: proc(p: ^ui.Probe, m: ^Model) {
	if !m.settings_open {
		ui.probe_frame(p)
		ui.probe_click(p, "Menu")
		ui.probe_advance(p, 10, 1.0 / 60)
	}
}

@(private = "file")
Settings_Case :: struct {
	m:    Model,
	prog: query.Progress_Result,
}

@(private = "file")
settings_frame :: proc(gtx: ^ui.Ctx, user: rawptr) {
	c := (^Settings_Case)(user)
	scheme := primer.theme_scheme(.Light)
	primer.use(&scheme, .Light)
	defer primer.use(nil) // scheme is this frame's own
	primer.use_fonts(FONTS)
	if ui.row(gtx, gap = 8) {
		settings_menu(gtx, &c.m, &c.prog)
	}
	about_dialog(gtx, &c.m)
}

// Rescan's shortcut is written in words off macOS: Linux's default face has no
// glyph for the Ctrl key cap the hint would draw.
@(test)
rescan_says_its_shortcut_in_letters_the_font_has :: proc(t: ^testing.T) {
	c: Settings_Case
	c.prog = {generation = 1, state = .Done, target = "/data"}
	defer model_destroy(&c.m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, settings_frame, &c, {800, 600}, fonts)
	defer render.headless_destroy(&h)
	p := &h.p
	testing.expect(t, ui.probe_click(p, "Menu"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Rescan"), "the menu is open")
	// The words are read with Rescan; macOS keeps its key caps.
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, "Ctrl+R") == (ODIN_OS != .Darwin), said)
}

// An unset choice follows the OS. Light and dark stay where they were set.
@(test)
an_unset_theme_follows_the_os :: proc(t: ^testing.T) {
	m: Model
	apply_theme(&m)
	testing.expect_value(t, m.dark, system_dark())
	m.theme = .Light
	apply_theme(&m)
	testing.expect(t, !m.dark)
	m.theme = .Dark
	apply_theme(&m)
	testing.expect(t, m.dark)
	m.theme = .Auto
	apply_theme(&m)
	testing.expect_value(t, m.dark, system_dark())
}

// sent is the last Command of type T the last frame sent, if it sent one.
@(private)
sent :: proc(p: ^ui.Probe, $T: typeid) -> (got: Maybe(T)) {
	for cmd in ui.probe_commands(p) {
		if v, ok := ui.command_as(cmd, command.Command); ok {
			if e, is := v.(T); is {
				got = e
			}
		}
	}
	return
}

// The gear's menu holds what the bar did: Stop while a scan runs and Rescan
// after, the theme as a row of three segments, and the languages in a
// submenu; a choice closes the menu, a segment does not. Auto follows the OS.
@(test)
settings_menu_holds_the_bar_actions :: proc(t: ^testing.T) {
	c: Settings_Case
	c.prog = {generation = 1, state = .Scanning, target = "/data"}
	defer model_destroy(&c.m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, settings_frame, &c, {800, 600}, fonts)
	defer render.headless_destroy(&h)
	p := &h.p

	testing.expect(t, !ui.probe_tagged(p, "Monitoring"), "closed to begin with")
	testing.expect(t, ui.probe_click(p, "Menu"))
	ui.probe_advance(p, 10, 1.0 / 60)
	for item in ([]string{"Export", "Stop", "Monitoring", "Licence", "Language", "Theme", "About Leita"}) {
		testing.expectf(t, ui.probe_tagged(p, item), "the menu has %s", item)
	}
	testing.expect(t, !ui.probe_tagged(p, "Rescan"), "no Rescan while a scan runs")
	testing.expect(t, ui.probe_click_top(p, "Stop"))
	testing.expect(t, sent(p, command.Stop) != nil, "Stop stops the scan")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !c.m.settings_open, "a choice closes the menu")

	c.prog.state = .Done
	testing.expect(t, choose(p, &c.m, "Rescan"))
	scan, scanned := sent(p, command.Scan).?
	testing.expect(t, scanned, "Rescan scans again")
	testing.expect_value(t, command.text_of(&scan.path), "/data")

	// The theme is a row with three segments, and a segment keeps the menu open.
	reopen(p, &c.m)
	testing.expect(t, ui.probe_click_top(p, "Dark theme"))
	testing.expect(t, c.m.dark, "the theme turned dark")
	testing.expect_value(t, c.m.theme, query.Theme_Choice.Dark)
	testing.expect_value(t, sent(p, command.Theme), Maybe(command.Theme)(command.Theme{choice = u8(query.Theme_Choice.Dark)}))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, c.m.settings_open, "a theme segment leaves the menu open")

	testing.expect(t, ui.probe_click_top(p, "Auto"))
	testing.expect_value(t, c.m.theme, query.Theme_Choice.Auto)
	testing.expect(t, c.m.dark == system_dark(), "auto follows the OS")
	testing.expect_value(t, sent(p, command.Theme), Maybe(command.Theme)(command.Theme{choice = u8(query.Theme_Choice.Auto)}))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, c.m.settings_open)

	testing.expect(t, choose(p, &c.m, "Language"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, c.m.language_open, "Language opens its submenu")
	testing.expect(t, ui.probe_click_top(p, "Deutsch"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect_value(t, c.m.locale, i18n.Locale.German)
	testing.expect(t, !c.m.settings_open && !c.m.language_open, "the choice closed both menus")
}

@(private = "file")
caption_is_dark :: proc(caption: [3]u8) -> bool {
	return caption[0] < 128
}

// The full window tells the platform its appearance on the first frame, and
// again when a light or dark choice, or auto following the OS, changes it.
@(test)
the_window_is_told_when_the_appearance_changes :: proc(t: ^testing.T) {
	m: Model
	model_init(&m, "")
	m.settings_read = true
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, view, &m, {1000, 700}, fonts)
	defer render.headless_destroy(&h)
	p := &h.p

	dark, caption, set := ui.probe_window_theme(p)
	testing.expect(t, set && dark == system_dark(), "the first frame tells the OS appearance")
	testing.expect(t, caption_is_dark(caption) == system_dark(), "the caption is that page")

	pin_theme(&m, !system_dark())
	ui.probe_frame(p)
	dark, caption, set = ui.probe_window_theme(p)
	testing.expect(t, set && dark == !system_dark(), "an explicit choice overrides the OS")
	testing.expect(t, caption_is_dark(caption) == dark, "the caption follows the choice")

	m.theme = .Auto
	ui.probe_frame(p)
	dark, caption, set = ui.probe_window_theme(p)
	testing.expect(t, set && dark == system_dark(), "auto follows the OS again")
	testing.expect(t, caption_is_dark(caption) == system_dark(), "the caption follows the OS")

	// The choice lands during the frame, after the caption was told. The
	// next frame tells the page it draws.
	testing.expect(t, choose(p, &m, "Theme"))
	ui.probe_advance(p, 10, 1.0 / 60)
	pick := "Dark theme" if !system_dark() else "Light theme"
	testing.expect(t, ui.probe_click_top(p, pick))
	ui.probe_frame(p)
	dark, caption, set = ui.probe_window_theme(p)
	testing.expect(t, set && dark == !system_dark(), "a menu choice is told with the frame that draws it")
	testing.expect(t, caption_is_dark(caption) == dark, "the caption is that page")
}

// A dialog chosen from the menu takes the focus, though the menu gives it back
// to the gear as it closes, and gives it back to the gear in turn.
@(test)
a_dialog_from_the_settings_menu_keeps_the_focus :: proc(t: ^testing.T) {
	c: Settings_Case
	defer model_destroy(&c.m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, settings_frame, &c, {800, 600}, fonts)
	defer render.headless_destroy(&h)
	p := &h.p

	testing.expect(t, choose(p, &c.m, "About Leita"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, c.m.about_open)
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expectf(t, strings.contains(said, `button "Close" focused`), "the dialog has the focus:\n%s", said)
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !c.m.about_open, "Escape closed it")
	said = ui.probe_semantics(p, context.temp_allocator)
	testing.expectf(t, strings.contains(said, `button "Menu" expandable focused`), "back to the gear:\n%s", said)
}

@(private = "file")
settings_headless :: proc(h: ^render.Headless, c: ^Settings_Case) {
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(h, settings_frame, c, {800, 600}, fonts)
}

// The Updates row's switch is the opt-in to automatic checks: it toggles
// and sends the command, and neither opens the Updates dialog nor closes the
// menu. The label still opens the dialog.
@(test)
the_updates_row_has_an_inline_switch_that_does_not_open_the_dialog :: proc(t: ^testing.T) {
	c: Settings_Case
	c.prog = {generation = 1, state = .Done, target = "/data"}
	defer model_destroy(&c.m)

	h: render.Headless
	settings_headless(&h, &c)
	defer render.headless_destroy(&h)

	p := &h.p
	reopen(p, &c.m)

	testing.expect(t, ui.probe_tagged(p, "Updates"))
	testing.expect(t, ui.probe_tagged(p, "Check for updates automatically"), "the row carries the switch")
	testing.expect(t, sent(p, command.Automatic_Checks) == nil, "the menu opts in to nothing")
	testing.expect(t, ui.probe_click_top(p, "Check for updates automatically"))
	if got, ok := sent(p, command.Automatic_Checks).?; testing.expect(t, ok, "the switch opts in") {
		testing.expect(t, got.on)
	}
	want, optimistic := c.m.checks_want.?
	testing.expect(t, optimistic && want, "the switch shows the click at once")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, c.m.settings_open, "the switch leaves the menu open")
	testing.expect_value(t, c.m.settings_dialog, Settings_Dialog.None)
	testing.expect(t, !c.m.updates_open, "and the dialog shut")

	// The host's answer settles it, and the switch turns it off again.
	ui.probe_deliver(p, query.Settings{}, query.Settings_Result{automatic_checks = true})
	ui.probe_advance(p, 4, 1.0 / 60)
	_, pending := c.m.checks_want.?
	testing.expect(t, !pending, "the host agreed")
	testing.expect(t, ui.probe_click_top(p, "Check for updates automatically"))
	if got, ok := sent(p, command.Automatic_Checks).?; testing.expect(t, ok) {
		testing.expect(t, !got.on, "it turns checks off")
	}
	testing.expect(t, c.m.settings_open && c.m.settings_dialog == .None)

	testing.expect(t, ui.probe_click_top(p, "Updates"))
	testing.expect_value(t, c.m.settings_dialog, Settings_Dialog.Updates)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !c.m.settings_open, "the label closes the menu")
	testing.expect(t, c.m.updates_open, "and opens the dialog")
}

// A failed write of the choice drops the switch's optimism, as the dialog's.
@(test)
the_updates_switch_follows_a_failed_save :: proc(t: ^testing.T) {
	c: Settings_Case
	defer model_destroy(&c.m)

	h: render.Headless
	settings_headless(&h, &c)
	defer render.headless_destroy(&h)

	p := &h.p
	reopen(p, &c.m)
	testing.expect(t, ui.probe_click_top(p, "Check for updates automatically"))
	ui.probe_deliver(p, query.Settings{}, query.Settings_Result{automatic_checks_unsaved = true})
	ui.probe_advance(p, 4, 1.0 / 60)
	_, pending := c.m.checks_want.?
	testing.expect(t, !pending, "the failed answer drops it")
	testing.expect(t, c.m.settings_open)
}

// Each theme segment applies its theme at once, sends it, and leaves the
// menu open; the row's arrows move the choice and Up and Down the rows.
@(test)
each_theme_segment_sets_the_theme_and_keeps_the_menu_open :: proc(t: ^testing.T) {
	c: Settings_Case
	defer model_destroy(&c.m)

	h: render.Headless
	settings_headless(&h, &c)
	defer render.headless_destroy(&h)

	p := &h.p
	reopen(p, &c.m)

	for name in ([]string{"Auto", "Light theme", "Dark theme"}) {
		testing.expectf(t, ui.probe_tagged(p, name), "the theme row has %s", name)
	}
	cases := [?]struct {
		name:   string,
		choice: query.Theme_Choice,
	}{{"Light theme", .Light}, {"Dark theme", .Dark}, {"Auto", .Auto}, {"Dark theme", .Dark}, {"Light theme", .Light}}
	for k in cases {
		testing.expectf(t, ui.probe_click_top(p, k.name), "click %s", k.name)
		testing.expect_value(t, c.m.theme, k.choice)
		testing.expect_value(t, sent(p, command.Theme), Maybe(command.Theme)(command.Theme{choice = u8(k.choice)}))
		switch k.choice {
		case .Light:
			testing.expect(t, !c.m.dark)
		case .Dark:
			testing.expect(t, c.m.dark)
		case .Auto, .Unset:
			testing.expect_value(t, c.m.dark, system_dark())
		}
		ui.probe_advance(p, 4, 1.0 / 60)
		testing.expectf(t, c.m.settings_open, "%s leaves the menu open", k.name)
	}

	// From the keyboard: focus the row, then Right and Left.
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 4, 1.0 / 60)
	c.m.theme = .Auto
	reopen(p, &c.m)
	for name := ui.probe_focus_name(p); name != "Theme"; name = ui.probe_focus_name(p) {
		ui.probe_key(p, .Down)
		if name == "Rescan" || name == "About Leita" {
			break
		}
	}
	testing.expect_value(t, ui.probe_focus_name(p), "Theme")
	ui.probe_key(p, .Right)
	testing.expect_value(t, c.m.theme, query.Theme_Choice.Light)
	ui.probe_key(p, .Right)
	testing.expect_value(t, c.m.theme, query.Theme_Choice.Dark)
	ui.probe_key(p, .Right)
	testing.expect_value(t, c.m.theme, query.Theme_Choice.Dark)
	ui.probe_key(p, .Left)
	testing.expect_value(t, c.m.theme, query.Theme_Choice.Light)
	testing.expect(t, c.m.settings_open)
	testing.expect_value(t, ui.probe_focus_name(p), "Theme")
}

// The title bar is a row of two segments: a segment sends the choice, keeps
// the menu open, and ends a flag's hold on the session.
@(test)
the_title_bar_row_keeps_the_choice :: proc(t: ^testing.T) {
	c: Settings_Case
	c.m.title_bar = .Custom
	c.m.title_bar_forced = true
	defer model_destroy(&c.m)

	h: render.Headless
	settings_headless(&h, &c)
	defer render.headless_destroy(&h)

	p := &h.p
	reopen(p, &c.m)
	for name in ([]string{"Custom", "System"}) {
		testing.expectf(t, ui.probe_tagged(p, name), "the title bar row has %s", name)
	}
	testing.expect(t, ui.probe_click_top(p, "System"))
	testing.expect_value(t, c.m.title_bar, query.Title_Bar_Choice.System)
	testing.expect(t, !c.m.title_bar_forced, "the person's choice replaces the flag")
	testing.expect_value(t, sent(p, command.Title_Bar), Maybe(command.Title_Bar)(command.Title_Bar{choice = u8(query.Title_Bar_Choice.System)}))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, c.m.settings_open, "a segment leaves the menu open")

	testing.expect(t, ui.probe_click_top(p, "Custom"))
	testing.expect_value(t, c.m.title_bar, query.Title_Bar_Choice.Custom)
}

// System is the platform's caption; custom is Unified on macOS and Drawn elsewhere.
@(test)
the_title_bar_choice_names_the_shells_mode :: proc(t: ^testing.T) {
	testing.expect_value(t, title_bar_mode(.System), ui.Title_Bar_Mode.System)
	custom := ui.Title_Bar_Mode.Unified if ODIN_OS == .Darwin else ui.Title_Bar_Mode.Drawn
	testing.expect_value(t, title_bar_mode(.Custom), custom)
	testing.expect_value(t, title_bar_mode(.Unset), custom)
}
