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

// monitor_says is what the host says to an open Monitoring dialog, with the licence
// it is held under.
@(private = "file")
monitor_says :: proc(r: ^Narrow_Rig, answer: query.Monitor_Result, unlocked := true) {
	ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = unlocked, trial_begun = !unlocked})
	ui.probe_deliver(&r.h.p, query.Monitor{}, answer)
}

// FIT_PLACES is a list of watched places, the second named long and failed.
@(private = "file")
fit_places := [?]query.Watched_Place {
	{place = "/home/ann", every = .Daily, scanned = true, started = 1700000000, bytes = 1 << 30, seconds = 2, warn_used = 80, fail_used = 95},
	{place = "/mnt/backup/archive/photos/2019/holiday-pictures-of-the-whole-family", every = .Weekly, scanned = true, started = 1700000000, problem = "the drive is not mounted", alerting = true, warn_used = 80, fail_used = 95, min_free = 20_000_000_000, full_within = 30, growth = true},
	{place = "/home/ada", every = .Hourly},
	{place = "/var/lib/docker", every = .Daily},
	{place = "/srv/data", every = .Weekly},
	{place = "/opt", every = .Daily},
	{place = "/usr/local", every = .Daily},
	{place = "/tmp", every = .Daily},
}

@(private = "file")
fit_hooks := [?]query.Hook {
	{url = "https://hooks.example.com/leita/a/very/long/path/to/a/receiver", secret = "s", paths = true, last_sent = 1700000000, waiting = 3, problem = "the server answered 500"},
	{url = "https://b.example.com/x", secret = "y"},
	{url = "https://c.example.com/x", secret = "y"},
}

@(private = "file")
fit_alerts := [?]query.Raised_Alert {
	{raised = 1700000000, text = "The disk under /mnt/backup is 91% used, past the warning at 80%."},
	{raised = 1700001000, text = "/home/ann grew 4 GB since its last scan, far faster than usual."},
	{raised = 1700002000, text = "The scan of /home/ada failed: permission denied"},
	{raised = 1700003000, text = "At this rate the disk under /srv/data is full in about 3 days."},
}

@(private = "file")
fit_unread := [?]string {
	"/top/Library/Containers/com.example.helper/Data/Library/Caches/com.example.WebContent/NetworkCache",
	"/top/Photos/Import",
	"/top/gone",
	"/top/Projects/archive/deep",
	"/top/moved",
	"/top/odd",
}

@(private = "file")
fit_reasons := [?]query.Unread_Reason{.Permission, .IO, .Missing, .Too_Long, .Changed, .Unknown}

// Each dialog in its most content-heavy static state.
@(private = "file")
fit_states := [?]Fit_State {
	{"About", proc(m: ^Model) {m.about_open = true}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Database{}, query.Database_Result{path = "/home/ann/.local/share/leita/history.db"})
		}},
	{"Updates idle", proc(m: ^Model) {m.updates_open = true}, nil},
	// A release the licence does not cover, an installer that owns the copy, and
	// a setting that could not be saved: every line Updates can stack.
	{"Updates heavy", proc(m: ^Model) {m.updates_open = true}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Update{}, query.Update_Result{state = .Available, latest = "v2.0.0", page = "https://example.com/r", coverage = .Later, guidance = .Package, paid_through = "2027-10-19T00:00:00Z", released = "2028-01-01T00:00:00Z"})
			ui.probe_deliver(&r.h.p, query.Settings{}, query.Settings_Result{automatic_checks_unsaved = true})
		}},
	// Monitoring, as the places and the warning vary: nothing but the list may scroll.
	{"Monitoring, no place", proc(m: ^Model) {m.monitor_open = true}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true})
		}},
	{"Monitoring, one place", proc(m: ^Model) {m.monitor_open = true}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true, watched = fit_places[:1]})
		}},
	{"Monitoring, six places", proc(m: ^Model) {m.monitor_open = true}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true, watched = fit_places[:6]})
		}},
	{"Monitoring, scans off", proc(m: ^Model) {m.monitor_open = true}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = false, scheduler = "systemd user timer leita-monitor.timer", recorder_shown = true, watched = fit_places[:2]})
		}},
	{"Monitoring, linger", proc(m: ^Model) {m.monitor_open = true}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true, watched = fit_places[:2], note = "Scheduled scans run only while ann is logged in. To run them always: loginctl enable-linger ann"})
		}},
	{"Monitoring, locked", proc(m: ^Model) {m.monitor_open = true}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = false, scheduler = "systemd", recorder_shown = true, watched = fit_places[:2]}, unlocked = false)
		}},
	{"Monitoring, recorder stopped", proc(m: ^Model) {m.monitor_open = true}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true, recorder_on = true, watched = fit_places[:2]})
		}},
	// The dialogs it opens: a place's alerts, with a field that did not read, and the
	// alerts raised and the webhooks, with a refusal.
	{"Alerts of a place", proc(m: ^Model) {m.monitor_open = true; limits_show(m, fit_places[1]); m.limits_bad = .Free}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true, watched = fit_places[:2]})
		}},
	{"Recent alerts", proc(m: ^Model) {m.monitor_open = true; m.hooks_open = true; m.hooks_tab = .Recent}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true, alerts = fit_alerts[:]})
		}},
	{"Webhooks", proc(m: ^Model) {m.monitor_open = true; m.hooks_open = true; m.hooks_tab = .Webhooks; m.monitor_answered = true; m.monitor_part = .Webhooks}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = true, scheduler = "systemd", recorder_shown = true, webhooks = fit_hooks[:], problem = "A webhook must use https; plain http is only for this machine.", testing = true})
		}},
	{"Webhooks locked", proc(m: ^Model) {m.monitor_open = true; m.hooks_open = true; m.hooks_tab = .Webhooks}, proc(r: ^Narrow_Rig) {
			monitor_says(r, {on = false, scheduler = "systemd", webhooks = fit_hooks[:2]}, unlocked = false)
		}},
	// Issues with every cause, a long path, and a stopped scan read slowly: the
	// flash, the count and the list.
	{"Issues", proc(m: ^Model) {}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Progress{}, query.Progress_Result{generation = 1, state = .Stopped, target = "/top", unread = 6, slow = true})
			ui.probe_deliver(&r.h.p, query.Unread_Folders{generation = 1}, query.Unread_Folders_Result{generation = 1, paths = fit_unread[:], reasons = fit_reasons[:], nodes = {1, 2, 3, 4, 5, 6}})
			r.m.status_open = true
		}},
	{"Export", proc(m: ^Model) {m.export_open = true}, nil},
	{"Export locked", proc(m: ^Model) {m.export_open = true}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true})
		}},
	{"Rename", proc(m: ^Model) {aim(m, LONG_NAMED); m.rename_open = true}, nil},
	{"Trash", proc(m: ^Model) {aim(m, LONG_NAMED); m.trash_open = true}, nil},
	{"Licence trial", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{trial_left = 30, unlocked = true})
		}},
	{"Licence ended", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true})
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
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true, offered = 1, problem = "Leita could not reach the licence server. Check the connection, or open the licence file from your receipt instead."})
		}},
	{"Licence renewal failed", proc(m: ^Model) {licence_show(m)}, proc(r: ^Narrow_Rig) {
			ui.probe_deliver(&r.h.p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true, renewal = "the licence server could not be reached"})
		}},
}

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

// MID_WINDOW is the tallest window a dialog still covers: 767 wide is narrow.
MID_WINDOW :: ops.Size{767, 600}

@(test)
no_dialog_scrolls_in_a_narrow_window_of_ordinary_height :: proc(t: ^testing.T) {
	for s in fit_states {
		r: Narrow_Rig
		fit_open(&r, s, MID_WINDOW, .English)
		defer narrow_rig_close(&r)

		testing.expectf(t, !moved_by_wheel(&r, BODY_PADDING), "%s scrolls at %v", s.name, MID_WINDOW)
	}
}

// A longer language fills a line sooner; every language still fits, at the
// smallest window and the narrow one that is taller.
@(test)
no_dialog_scrolls_in_the_smallest_window_in_any_language :: proc(t: ^testing.T) {
	for locale in msg.OFFERED {
		for size in ([]ops.Size{MIN_WINDOW, MID_WINDOW}) {
			for s in fit_states {
				r: Narrow_Rig
				fit_open(&r, s, size, locale)
				defer narrow_rig_close(&r)

				testing.expectf(t, !moved_by_wheel(&r, BODY_PADDING), "%s scrolls in %v at %v", s.name, locale, size)
			}
		}
	}
}

// Of Monitoring only the list of places scrolls: the wheel over it moves its rows,
// and the switch, the heading, the field and the footer, which are not in it, stay.
@(test)
only_the_places_scroll_in_a_small_window :: proc(t: ^testing.T) {
	for size in ([]ops.Size{MIN_WINDOW, MID_WINDOW}) {
		r: Narrow_Rig
		narrow_rig_open(&r, size)
		defer narrow_rig_close(&r)

		p := &r.h.p
		r.m.monitor_open = true
		ui.probe_advance(p, 2, 1.0 / 60)
		monitor_says(&r, {on = true, scheduler = "systemd", recorder_shown = true, watched = fit_places[:]})
		ui.probe_advance(p, 20, 1.0 / 60)

		static := [?]string{"Scheduled scans", "Alerts and webhooks", tr(.Watch_Place), tr(.Record_Changes), "Monitoring"}
		before: [len(static)]ops.Rect
		for name, i in static {
			before[i] = ui.probe_bounds(p, name)
			testing.expectf(t, before[i].h > 0, "%s is not drawn at %v", name, size)
		}
		foot, _ := last_tag(p, "Close")
		row := ui.probe_bounds(p, "/home/ann")
		if !testing.expectf(t, row.h > 0, "the first place is not drawn at %v", size) {continue}
		list_foot := ui.probe_bounds(p, tr(.Watch_Place)).y
		last_row := ui.probe_bounds(p, "/tmp")
		testing.expectf(t, last_row.h == 0 || last_row.y + last_row.h > list_foot, "all the places fit in the list at %v", size)

		ui.probe_scroll_at(p, {row.x + 20, row.y + 4}, 300)
		ui.probe_advance(p, 15, 1.0 / 60)
		testing.expectf(t, ui.probe_bounds(p, "/home/ann").y != row.y, "the list did not scroll at %v", size)
		for name, i in static {
			testing.expectf(t, ui.probe_bounds(p, name) == before[i], "%s moved with the list at %v", name, size)
		}
		after, _ := last_tag(p, "Close")
		testing.expect_value(t, after, foot)
	}
}

// Monitoring is as tall with no place as with six, and with each warning: the
// recorder under the list and the dialog's own box stay where they are, whatever
// the window.
@(test)
monitoring_holds_its_shape_through_every_state :: proc(t: ^testing.T) {
	sizes := [?]ops.Size{MIN_WINDOW, MID_WINDOW, {1280, 800}}
	for size in sizes {
		marks: [dynamic]ops.Rect
		defer delete(marks)

		for s in fit_states {
			if !strings.has_prefix(s.name, "Monitoring, ") {
				continue
			}

			r: Narrow_Rig
			fit_open(&r, s, size, .English)
			defer narrow_rig_close(&r)

			p := &r.h.p
			mark := ui.probe_bounds(p, tr(.Record_Changes))
			dialog := ui.probe_bounds(p, "Monitoring")
			if len(marks) == 0 {
				testing.expectf(t, mark.h > 0 && dialog.h > 0, "%s: the recorder %v and the dialog %v are drawn at %v", s.name, mark, dialog, size)
				append(&marks, mark, dialog)
				continue
			}
			testing.expectf(t, mark == marks[0], "%s: the recorder is at %v, not %v at %v", s.name, mark, marks[0], size)
			testing.expectf(t, dialog == marks[1], "%s: the dialog is %v, not %v at %v", s.name, dialog, marks[1], size)
		}
	}
}

// The dialogs Monitoring opens cover a narrow window, as it does.
@(test)
monitoring_sub_dialogs_cover_a_narrow_window :: proc(t: ^testing.T) {
	names := [?]string{"Alerts of a place", "Recent alerts", "Webhooks"}
	titles := [?]string{"Alerts", "Alerts and webhooks", "Alerts and webhooks"}
	for size in ([]ops.Size{MIN_WINDOW, MID_WINDOW}) {
		for name, i in names {
			found := 0
			defer testing.expectf(t, found == 1, "%s is one of the states", name)

			for s in fit_states {
				if s.name != name {
					continue
				}
				found += 1
				r: Narrow_Rig
				fit_open(&r, s, size, .English)
				defer narrow_rig_close(&r)

				b, _ := semantic_rect(&r.h.p, titles[i], "dialog")
				testing.expectf(t, b == ops.Rect{0, 0, size.x, size.y}, "%s at %v is %v", name, size, b)
			}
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
