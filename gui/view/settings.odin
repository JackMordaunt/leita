package leita_view

import "jm:i18n"
import "jm:ui"
import "jm:ui/primer"

import "../../version"
import "../command"
import "../query"

/*
The window opens as the person left it: the language they picked and the theme
they chose, which the host keeps between runs (gui/app/settings.odin). The view
asks once. Until that answer, and when the choice is auto or was never made,
the theme follows the OS (apply_theme). A stored light or dark choice overrides
it, including one pinned before the answer (pin_theme). Each choice is sent to
the host as it is made (language_menu, theme_item).
*/

// recall_settings puts what the person chose in an earlier run in use, once.
@(private)
recall_settings :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if m.settings_read {
		return
	}
	r, _ := ui.need(gtx, query.Settings{}, query.Settings_Result)
	if r == nil {
		return
	}
	m.settings_read = true
	m.trial_seen = r.trial_dismissed
	m.recommend_dismissed = r.recommend_offered
	if r.language != "" {
		if locale, ok := i18n.locale_match(r.language); ok {
			set_language(m, locale)
		}
	}
	if !m.title_bar_forced && r.title_bar != .Unset {
		m.title_bar = r.title_bar
	}
	// A light or dark choice wins over one pinned for a capture or a story.
	// Auto does not, so that pin is not undone by an absent setting.
	switch r.theme {
	case .Light, .Dark:
		m.theme = r.theme
	case .Auto, .Unset:
		if m.theme != .Light && m.theme != .Dark {
			m.theme = .Auto
		}
	}
}

// tell_window asks the platform to match the appearance this frame draws:
// the caption and the taskbar icon. Call it after apply_theme, before a
// choice in the frame can change m.dark. The first frame asks, and a
// later one when that appearance changes.
@(private)
tell_window :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if gtx.router == nil || (m.told && m.told_dark == m.dark) {
		return
	}
	m.told = true
	m.told_dark = m.dark
	ui.set_window_theme(gtx, m.dark, primer.color(.Bg_Color_Default))
}

// title_bar_mode is the shell's caption for choice: Leita's own bar is Unified on
// macOS, where the traffic lights stay native, and Drawn elsewhere.
title_bar_mode :: proc(choice: query.Title_Bar_Choice) -> ui.Title_Bar_Mode {
	if choice == .System {
		return .System
	}
	return .Unified when ODIN_OS == .Darwin else .Drawn
}

// tell_title_bar asks the shell to switch the caption when the choice differs
// from the one it was last asked for. Nothing is asked before a choice: the
// window opened in the one run was given.
@(private)
tell_title_bar :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if m.title_bar == .Unset || m.title_bar == m.title_bar_told {
		return
	}
	m.title_bar_told = m.title_bar
	ui.set_title_bar(gtx, title_bar_mode(m.title_bar))
}

// set_title_bar puts choice in use now and asks the host to keep it. The
// person's choice replaces a flag's for the rest of the session.
@(private)
set_title_bar :: proc(gtx: ^ui.Ctx, m: ^Model, choice: query.Title_Bar_Choice) {
	m.title_bar = choice
	m.title_bar_forced = false
	ui.command(gtx, command.Command(command.Title_Bar{choice = u8(choice)}))
}

// apply_theme resolves the choice into the appearance this frame draws.
// Unset and Auto follow the OS, so a change there shows on a later frame.
@(private)
apply_theme :: proc(m: ^Model) {
	switch m.theme {
	case .Light:
		m.dark = false
	case .Dark:
		m.dark = true
	case .Unset, .Auto:
		m.dark = system_dark()
	}
}

// pin_theme forces light or dark, rather than following the OS.
pin_theme :: proc(m: ^Model, dark: bool) {
	m.theme = .Dark if dark else .Light
	m.dark = dark
}

// set_theme puts choice in use and asks the host to keep it.
@(private)
set_theme :: proc(gtx: ^ui.Ctx, m: ^Model, choice: query.Theme_Choice) {
	m.theme = choice
	apply_theme(m)
	ui.command(gtx, command.Command(command.Theme{choice = u8(choice)}))
}

/*
settings_menu is the gear at the end of the toolbar and the menu it opens, which
holds everything the bar does but search: Export, Stop or Rescan, Monitoring,
Activity, the licence, the language, the theme, Updates and About. Kept in one menu, the
bar is the location and the gear whatever the window's width or the scan's
state.

A choice that opens a dialog waits for the menu to hand focus back to the gear,
which it does the frame after it closes: opened at once, the dialog would lose
its focus to the gear, and give it back on closing to the menu item that is no
longer there.
*/
@(private)
settings_menu :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result, size := primer.Button_Size.Medium) {
	// The menu hangs from the gear, drawn after it in one stack, as
	// primer.action_menu_button asks of its menu (jm/ui/primer/menus.odin).
	ui.stack(gtx)
	if primer.icon_button(
		gtx,
		.Gear,
		tr(.Settings),
		.Invisible,
		size,
		expanded = m.settings_open,
		no_tooltip = true,
	) {
		m.settings_open = !m.settings_open
	}
	gear := ui.last_widget(gtx)
	// Its own tooltip, so the name a reader hears stays "Menu" and the key is said
	// beside it as the magnifier says Ctrl+F; the open menu stands in its place.
	primer.tooltip(gtx, "" if m.settings_open else trf(gtx, .Name_Keys, tr(.Settings), MENU_KEYS), gear)
	if m.settings_open {
		m.settings_dialog = .None
	} else if m.settings_dialog != .None && ui.focused(gtx) == gear.id {
		switch m.settings_dialog {
		case .None:
		case .Export:
			export_show(gtx, m)
		case .Monitoring:
			monitor_show(m, prog)
		case .Licence:
			licence_show(m)
		case .Activity:
			m.record_open = true
		case .Updates:
			m.updates_open = true
		case .About:
			m.about_open = true
		}
		m.settings_dialog = .None
	}
	menu := primer.action_menu_open(gtx, &m.settings_open, gear, align = .End, name = tr(.Settings))
	defer primer.action_menu_close(&menu)
	if !menu.visible {
		return
	}
	// Where to look, with the keys that do it from anywhere.
	has_scan := prog != nil && prog.generation != 0
	if has_scan &&
	   primer.action_menu_item(
		   &menu,
		   tr(.Search),
		   leading = .Search,
		   trailing_text = SEARCH_TEXT,
		   hint = SEARCH_HINT,
	   ) {
		close_search(m)
		open_search(m)
	}
	if len(m.trail) > 0 &&
	   primer.action_menu_item(
		   &menu,
		   tr(.Location),
		   leading = .File_Directory,
		   trailing_text = LOCATION_TEXT,
		   hint = LOCATION_HINT,
	   ) {
		close_search(m)
		edit_location(m, crumb_path(gtx, m.trail[:]))
	}
	if has_scan || len(m.trail) > 0 {
		primer.action_menu_divider(&menu)
	}
	if export_item(&menu, m, prog) {
		m.settings_dialog = .Export
	}
	switch {
	case prog != nil && prog.state == .Scanning:
		if primer.action_menu_item(&menu, tr(.Stop), leading = .Square_Fill, variant = .Danger) {
			ui.command(gtx, command.Command(command.Stop{}))
		}
	case can_rescan(prog):
		if primer.action_menu_item(
			&menu,
			tr(.Rescan),
			leading = .Sync,
			trailing_text = RESCAN_TEXT,
			hint = RESCAN_HINT,
		) {
			rescan(gtx, prog)
		}
	}
	// Monitoring is Pro: a locked copy marks it, and the dialog says why.
	pro_cue := "" if unlocked(gtx, m) else PRO_CUE
	if primer.action_menu_item(&menu, tr(.Monitoring), leading = .Pulse, trailing_text = pro_cue) {
		m.settings_dialog = .Monitoring
	}
	if primer.action_menu_item(&menu, tr(.Activity), leading = .History) {
		m.settings_dialog = .Activity
	}
	primer.action_menu_divider(&menu)
	if licence_item(gtx, &menu) {
		m.settings_dialog = .Licence
	}
	language_item(&menu, m)
	theme_item(gtx, &menu, m)
	title_bar_item(gtx, &menu, m)
	if updates_item(gtx, &menu, m) {
		m.settings_dialog = .Updates
	}
	if primer.action_menu_item(&menu, trf(gtx, .About, version.PRODUCT), leading = .Info) {
		m.settings_dialog = .About
	}
	language_menu(gtx, &menu, m)
}

// THEME_CHOICES are the theme row's segments, in order.
THEME_CHOICES :: [3]query.Theme_Choice{.Auto, .Light, .Dark}

// theme_item is the settings menu's Theme: a row with the choice as a
// three-segment control, Auto, Light and Dark, where Auto follows the OS.
// A segment applies its theme at once and the menu stays open. The row's
// own click or Enter takes the next theme, and Left and Right the
// neighbour, as primer.action_menu_item_segmented does.
@(private)
theme_item :: proc(gtx: ^ui.Ctx, menu: ^primer.Action_Menu, m: ^Model) {
	segments := [3]primer.Segment {
		{label = tr(.Theme_Auto), icon = .Device_Desktop},
		{label = tr(.Theme_Light), icon = .Sun},
		{label = tr(.Theme_Dark), icon = .Moon},
	}
	choices := THEME_CHOICES
	picked := 0
	for c, i in choices {
		if c == m.theme {
			picked = i
		}
	}

	if primer.action_menu_item_segmented(
		menu,
		tr(.Theme),
		segments[:],
		&picked,
		leading = .Moon if m.dark else .Sun,
	) {
		set_theme(gtx, m, choices[picked])
	}
}

// TITLE_BAR_CHOICES are the title bar row's segments, in order.
TITLE_BAR_CHOICES :: [2]query.Title_Bar_Choice{.Custom, .System}

// title_bar_item is the settings menu's Title bar: Custom is Leita's own bar,
// System the platform's. A segment switches the window's caption at once.
@(private)
title_bar_item :: proc(gtx: ^ui.Ctx, menu: ^primer.Action_Menu, m: ^Model) {
	segments := [2]primer.Segment{{label = tr(.Title_Bar_Custom)}, {label = tr(.Title_Bar_System)}}
	choices := TITLE_BAR_CHOICES
	picked := 0
	for c, i in choices {
		if c == m.title_bar {
			picked = i
		}
	}

	if primer.action_menu_item_segmented(menu, tr(.Title_Bar), segments[:], &picked, leading = .Browser) {
		set_title_bar(gtx, m, choices[picked])
	}
}

// updates_item is the settings menu's Updates. Its label opens the Updates
// dialog, so it returns true on the frame it is chosen; its switch is the
// opt-in to automatic checks, as the dialog's is (automatic_checks), and
// neither opens the dialog nor closes the menu.
@(private)
updates_item :: proc(gtx: ^ui.Ctx, menu: ^primer.Action_Menu, m: ^Model) -> bool {
	on, _ := automatic_checks(gtx, m)
	chosen, flipped := primer.action_menu_item_switch(menu, tr(.Updates), &on, tr(.Automatic_Checks), leading = .Desktop_Download)
	if flipped {
		set_automatic_checks(gtx, m, on)
	}
	return chosen
}

// PRO_CUE is the mark on a menu item that needs Pro, once Pro is off. Pro is
// the tier's name, as PDF is a format's, so it is not translated.
PRO_CUE :: "Pro"

// RESCAN_HINT and RESCAN_TEXT are Rescan's shortcut in the menu: key caps on
// macOS, the words elsewhere. jm's condensed hint writes Ctrl as U+2303 on every
// system (key_label, jm/ui/primer/actions.odin). Liberation Sans, the Linux
// default face (jm/ui/font.odin), has no U+2303 in its cmap, checked with
// fontTools on 2026-10-24, so the menu drew a blank box; Windows menus spell
// the key out too.
RESCAN_HINT :: "Mod+R" when ODIN_OS == .Darwin else ""
RESCAN_TEXT :: "" when ODIN_OS == .Darwin else "Ctrl+R"

// SEARCH_HINT, SEARCH_TEXT, LOCATION_HINT and LOCATION_TEXT are Search's and the
// location's shortcuts, written as Rescan's are. The tooltips of their icons say
// them in words alone (SEARCH_KEYS, LOCATION_KEYS).
SEARCH_HINT :: "Mod+F" when ODIN_OS == .Darwin else ""
SEARCH_TEXT :: "" when ODIN_OS == .Darwin else "Ctrl+F"
LOCATION_HINT :: "Mod+L" when ODIN_OS == .Darwin else ""
LOCATION_TEXT :: "" when ODIN_OS == .Darwin else "Ctrl+L"
SEARCH_KEYS :: "⌘F" when ODIN_OS == .Darwin else SEARCH_TEXT
LOCATION_KEYS :: "⌘L" when ODIN_OS == .Darwin else LOCATION_TEXT

// MENU_KEYS is the key that opens the Menu from anywhere, said in the gear's tooltip.
MENU_KEYS :: "F10"

// Settings_Dialog is the dialog a choice in the settings menu opens once the menu
// has given focus back to the gear.
Settings_Dialog :: enum u8 {
	None,
	Export,
	Monitoring,
	Licence,
	Activity,
	About,
	Updates,
}
