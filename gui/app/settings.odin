package leita_app

import "core:fmt"
import "core:strings"

import "jm:i18n"
import "jm:sqlite3"
import "jm:ui"

import "../../settings"
import "../../history"
import "../command"
import "../query"

/*
What the person chose, kept between runs in the settings store beside the
history store: the language picked from the toolbar's menu and the theme. The
window asks for them once (query.Settings) and opens as they were left; each
choice it sends is written at once.

A store that cannot be opened leaves the language at the system's and the theme
following the OS for the session: nothing else depends on it.
*/

// settings_open opens the store at path, or leaves settings unkept for "".
settings_open :: proc(d: ^Desk, path: string) {
	if path == "" {
		return
	}
	st := new(settings.Store)
	if err := settings.open(st, path); err != nil {
		fmt.eprintln("leita: settings will not be kept:", path, err)
		storage_problem_set(&d.settings_problem, history.describe(err))
		free(st)
		return
	}
	d.settings = st
	update_restore(d)
	recommend_restore(d)
}

// update_restore reads the shared check and the dismissed version. Absent
// stays off: an older store has no updates key.
update_restore :: proc(d: ^Desk, allocator := context.allocator) {
	d.update_checked = update_checked_load(d)
	delete(d.update_dismissed, allocator)
	d.update_dismissed = update_dismissed_load(d, allocator)
}

settings_close :: proc(d: ^Desk) {
	delete(d.settings_problem)
	d.settings_problem = ""
	if d.settings != nil {
		settings.close(d.settings)
		free(d.settings)
		d.settings = nil
	}
}

// These are command.Theme's choice. command does not import this package.
#assert(u8(query.Theme_Choice.Unset) == 0)
#assert(u8(query.Theme_Choice.Light) == 1)
#assert(u8(query.Theme_Choice.Dark) == 2)
#assert(u8(query.Theme_Choice.Auto) == 3)
//review:ignore commented-out-code these #assert lines are compile-time checks that the caption choice stays 1 and 2, not commented-out code
#assert(u8(query.Title_Bar_Choice.Custom) == 1)
#assert(u8(query.Title_Bar_Choice.System) == 2)

settings_answer :: proc(d: ^Desk, allocator := context.temp_allocator) -> query.Settings_Result {
	r: query.Settings_Result
	// Absent, unreadable, and anything that is not light or dark follow the OS.
	r.theme = .Auto
	r.title_bar = query.DEFAULT_TITLE_BAR
	// The unsaved flag is reported even when nothing is kept, so Updates can
	// say that checks are off for this session.
	if d.update_save_failed {
		r.automatic_checks_unsaved = true
	}
	if d.settings == nil {
		return r
	}
	if value, ok := settings.get(d.settings, settings.TRIAL_DISMISSED, allocator); ok {
		r.trial_dismissed = value == "yes"
	}
	if value, ok := settings.get(d.settings, settings.RECOMMEND_OFFERED, allocator); ok {
		r.recommend_offered = value == "yes"
	}
	if tag, ok := settings.get(d.settings, settings.LANGUAGE, allocator); ok {
		r.language = tag
	}
	if theme, ok := settings.get(d.settings, settings.THEME, allocator); ok {
		switch theme {
		case "light":
			r.theme = .Light
		case "dark":
			r.theme = .Dark
		case "auto":
			r.theme = .Auto
		}
	}
	if bar, ok := settings.get(d.settings, settings.TITLE_BAR, allocator); ok {
		switch bar {
		case "custom":
			r.title_bar = .Custom
		case "system":
			r.title_bar = .System
		}
	}
	// A choice this session could not write stays off, whatever the store says.
	if !d.update_save_failed {
		if value, found := settings.get(d.settings, settings.UPDATES, allocator); found {
			r.automatic_checks = value == "on"
		}
	}
	return r
}

// remember_language keeps the language the person picked.
remember_language :: proc(d: ^Desk, c: command.Language) {
	if d.settings == nil || !c.chosen || int(c.locale) >= len(i18n.Locale) {
		return
	}
	keep_setting(d, settings.LANGUAGE, i18n.locale_tag(i18n.Locale(c.locale)))
}

// remember_theme keeps the theme the person picked. Unset is not a choice.
remember_theme :: proc(d: ^Desk, c: command.Theme) {
	if d.settings == nil {
		return
	}
	value: string
	switch query.Theme_Choice(c.choice) {
	case .Light:
		value = "light"
	case .Dark:
		value = "dark"
	case .Auto:
		value = "auto"
	case .Unset:
		return
	}
	keep_setting(d, settings.THEME, value)
}

// remember_title_bar keeps the caption the person picked. Unset is not a choice.
remember_title_bar :: proc(d: ^Desk, c: command.Title_Bar) {
	if d.settings == nil {
		return
	}
	value: string
	switch query.Title_Bar_Choice(c.choice) {
	case .Custom:
		value = "custom"
	case .System:
		value = "system"
	case .Unset:
		return
	}

	keep_setting(d, settings.TITLE_BAR, value)
}

// title_bar_mode is the shell's caption for choice. Leita's own bar is Unified
// on macOS, where the traffic lights stay native, and Drawn elsewhere. The
// window host asks for this; it does not import view, which the child reloads.
//review:ignore already-named view cannot import app, whose tests import view, so the host's mapping cannot call view.title_bar_mode
title_bar_mode :: proc(choice: query.Title_Bar_Choice) -> ui.Title_Bar_Mode {
	if choice == .System {
		return .System
	}
	return .Unified when ODIN_OS == .Darwin else .Drawn
}

// remember_updates keeps the opt-in. Off is written, so a later run stays
// off; a store that never had the key stays off without this write. A
// missing store or a failed write leaves checks off for this session and
// leaves the stored choice for the next launch. It does not try again.
remember_updates :: proc(d: ^Desk, on: bool) {
	if d.settings == nil {
		d.update_save_failed = true
		fmt.eprintln("leita: could not keep the update choice: settings are not open")
		return
	}
	if err := settings.set(d.settings, settings.UPDATES, "on" if on else "off"); err != nil {
		d.update_save_failed = true
		fault := err.(sqlite3.Fault) or_else sqlite3.Fault{}
		fmt.eprintln("leita: could not keep the update choice:", fault.text)
		delete(fault.text, d.settings.db.allocator)
		return
	}
	d.update_save_failed = false
}

// remember_trial_dismissal keeps the explicit dismissal between runs.
remember_trial_dismissal :: proc(d: ^Desk) {
	if d.settings != nil {
		keep_setting(d, settings.TRIAL_DISMISSED, "yes")
	}
}

// recommend_restore reads whether the product-link offer was already made.
recommend_restore :: proc(d: ^Desk, allocator := context.temp_allocator) {
	if d.settings == nil {
		return
	}
	if value, ok := settings.get(d.settings, settings.RECOMMEND_OFFERED, allocator); ok {
		d.recommend_offered = value == "yes"
	}
}

// remember_recommend_offered keeps the product-link offer so it is made once.
remember_recommend_offered :: proc(d: ^Desk) {
	d.recommend_offered = true
	if d.settings != nil {
		keep_setting(d, settings.RECOMMEND_OFFERED, "yes")
	}
}

// remember_dismiss hides the notice for version until a different one is
// published. Updates can still show it.
remember_dismiss :: proc(d: ^Desk, version: string, allocator := context.allocator) {
	if d.settings != nil {
		keep_setting(d, settings.UPDATE_DISMISSED, version)
	}
	delete(d.update_dismissed, allocator)
	d.update_dismissed = strings.clone(version, allocator)
}

@(private = "file")
keep_setting :: proc(d: ^Desk, key, value: string) {
	if err := settings.set(d.settings, key, value); err != nil {
		fmt.eprintln("leita: could not keep the setting", key, err)
		storage_problem_set(&d.settings_problem, history.describe(err))
		fault := err.? or_else {}
		delete(fault.text, d.settings.db.allocator)
	} else {
		storage_problem_set(&d.settings_problem, "")
	}
}
