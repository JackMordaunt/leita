package leita_view

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../msg"
import "../query"

@(private = "file")
Monitor_Rig :: struct {
	m: Model,
	h: render.Headless,
}

// monitor_open opens the window on a scan with the Monitoring dialog up, the
// host saying scans are not scheduled.
@(private = "file")
monitor_open :: proc(s: ^Monitor_Rig) {
	model_init(&s.m, "/top")
	s.m.settings_read = true
	s.m.monitor_open = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&s.h, view, &s.m, {1000, 700}, fonts)
	ui.probe_deliver(
		&s.h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Scanning, target = "/top"},
	)
	ui.probe_deliver(&s.h.p, query.Licence{}, query.Licence_Result{unlocked = true})
	monitor_answer(s, {on = false, scheduler = "systemd"})
	// The dialog is taller than the window now that it carries webhooks, so it
	// scrolls; let it settle, so a click lands where the last frame drew.
	ui.probe_advance(&s.h.p, 30, 1.0 / 60)
}

// monitor_answer is the host answering the Monitoring dialog with r, laid out.
@(private = "file")
monitor_answer :: proc(s: ^Monitor_Rig, r: query.Monitor_Result) {
	ui.probe_deliver(&s.h.p, query.Monitor{}, r)
	ui.probe_frame(&s.h.p)
	ui.probe_frame(&s.h.p)
}

@(private = "file")
monitor_close :: proc(s: ^Monitor_Rig) {
	render.headless_destroy(&s.h)
	model_destroy(&s.m)
}

// semantic_rect is the box the semantics give the node named name, a button, a
// combo box, a switch or a dialog: a place's controls share their labels with its
// neighbours', and a dialog its title with the button that opens it, so these are
// told apart by the names that say whose they are.
@(private)
semantic_rect :: proc(p: ^ui.Probe, name: string, kind := "") -> (box: ops.Rect, found: bool) {
	said := ui.probe_semantics(p, context.temp_allocator)
	at := strings.index(said, fmt.tprintf("%s%q", fmt.tprintf("%s ", kind) if kind != "" else "", name))
	if at < 0 {
		return
	}
	line := said[at:]
	if nl := strings.index(line, "\n"); nl >= 0 {
		line = line[:nl]
	}
	i := strings.last_index(line, " at ")
	if i < 0 {
		return
	}
	parts := strings.split_multi(line[i + 4:], {",", " ", "x"}, context.temp_allocator)
	if len(parts) != 4 {
		return
	}
	box.x, _ = strconv.parse_f32(parts[0])
	box.y, _ = strconv.parse_f32(parts[1])
	box.w, _ = strconv.parse_f32(parts[2])
	box.h, _ = strconv.parse_f32(parts[3])
	return box, true
}

// click_named clicks the node semantic_rect finds, at its centre.
@(private)
click_named :: proc(p: ^ui.Probe, name: string) -> bool {
	box, found := semantic_rect(p, name)
	if found {
		ui.probe_click_at(p, {box.x + box.w / 2, box.y + box.h / 2})
	}
	return found
}

// open_alerts_and_webhooks opens the dialog of alerts and webhooks, at its
// webhooks when webhooks is set.
@(private)
open_alerts_and_webhooks :: proc(p: ^ui.Probe, webhooks := false) -> bool {
	ok := ui.probe_click_top(p, "Alerts and webhooks")
	ui.probe_advance(p, 20, 1.0 / 60)
	if ok && webhooks {
		ok = ui.probe_click_top(p, "Webhooks")
		ui.probe_advance(p, 20, 1.0 / 60)
	}
	return ok
}

// The switch's state: what the dialog says scheduled scans are. The switch
// is small and carries no On or Off word; its semantics say it.
@(private = "file")
say_switch :: proc(p: ^ui.Probe) -> string {
	said := ui.probe_semantics(p, context.temp_allocator)
	at := strings.index(said, `switch "Scheduled scans"`)
	if at < 0 {
		return ""
	}
	line := said[at:]
	if nl := strings.index(line, "\n"); nl >= 0 {
		line = line[:nl]
	}
	return "On" if strings.contains(line, " checked") else "Off"
}

// A click on Scheduled scans sends the change and shows it at once; the switch
// holds it, taking no second flip, until the host answers, then shows the
// host's value, which is the same when the change was made and the old one
// when it was refused.
@(test)
scheduled_scans_switch_holds_the_click_until_the_host_answers :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p

	testing.expect_value(t, say_switch(p), "Off")
	// A small switch with no On or Off beside it, as the menu's and Updates' are.
	testing.expect(t, !ui.probe_tagged(p, "Off") && !ui.probe_tagged(p, "On"), "no status word")
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"), "the switch is clicked")
	c, ok := sent(p, command.Monitoring).?
	testing.expect(t, ok, "the click sends Monitoring")
	testing.expect(t, c.on, "turned on")
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect_value(t, say_switch(p), "On")

	// A second click while the host works sends nothing and changes nothing.
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	_, again := sent(p, command.Monitoring).?
	testing.expect(t, !again, "no second Monitoring while one is in flight")
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect_value(t, say_switch(p), "On")

	// Made: the switch stays as clicked, and takes the next flip.
	monitor_answer(&s, {on = true, scheduler = "systemd", changed = 1})
	testing.expect_value(t, say_switch(p), "On")
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	c, ok = sent(p, command.Monitoring).?
	testing.expect(t, ok && !c.on, "the next click turns it off")
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect_value(t, say_switch(p), "Off")

	// Refused: the switch goes back to what the host has.
	monitor_answer(&s, {on = true, scheduler = "systemd", changed = 2, problem = "no"})
	testing.expect_value(t, say_switch(p), "On")
	testing.expect(t, ui.probe_tagged(p, "no"), "the refusal is shown")
}

// The recorder's switch shows only where the host offers it (Linux): a click sends
// Recording and holds until the host answers; installed but not running, the
// dialog says so.
@(test)
recorder_switch_shows_where_offered_and_sends_recording :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p
	testing.expect(
		t,
		!ui.probe_tagged(p, "Record changes as they happen"),
		"shown where not offered",
	)

	monitor_answer(&s, {scheduler = "systemd", recorder_shown = true})
	testing.expect(
		t,
		ui.probe_tagged(p, "Record changes as they happen"),
		"not shown where offered",
	)
	testing.expect(
		t,
		ui.probe_click_top(p, "Record changes as they happen"),
		"the switch is clicked",
	)
	c, ok := sent(p, command.Recording).?
	testing.expect(t, ok && c.on, "the click sends Recording on")
	testing.expect(t, ui.probe_click_top(p, "Record changes as they happen"))
	_, again := sent(p, command.Recording).?
	testing.expect(t, !again, "no second Recording while one is in flight")

	monitor_answer(
		&s,
		{scheduler = "systemd", changed = 1, recorder_shown = true, recorder_on = true},
	)
	stopped := tr(.Record_Changes_Stopped_Short)
	testing.expect(t, ui.probe_tagged(p, stopped), "a recorder not running is not said")
	testing.expect(t, !ui.probe_tagged(p, tr(.Record_Changes_Running)), "a stopped recorder is said to run")
	monitor_answer(
		&s,
		{
			scheduler = "systemd",
			changed = 1,
			recorder_shown = true,
			recorder_on = true,
			recorder_running = true,
		},
	)
	testing.expect(t, !ui.probe_tagged(p, stopped), "a running recorder is said to have stopped")
	testing.expect(t, ui.probe_tagged(p, tr(.Record_Changes_Running)), "a running recorder is not said to run")
}

// The field's folder button opens the folder dialog where the field points; the
// folder chosen fills the field, and a cancel or a platform with no dialog
// leaves what was typed.
@(test)
watch_field_folder_button_fills_the_field_from_the_folder_dialog :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p
	ui.text_set(&s.m.watch_text, "/top")
	// The dialog settles where it opens, so the small button is where it is drawn.
	ui.probe_advance(p, 30, 1.0 / 60)

	testing.expect(t, ui.probe_click_top(p, "Choose a folder to watch"), "the folder button")
	q, asked := ui.probe_picking(p)
	testing.expect(t, asked, "the folder dialog opened")
	testing.expect_value(t, q.kind, ui.Pick_Kind.Folder)
	testing.expect_value(t, q.start, "/top")
	testing.expect(t, ui.probe_pick(p, "/some/dir"))
	ui.probe_frame(p)
	testing.expect_value(t, ui.text_string(&s.m.watch_text), "/some/dir")
	_, watched := sent(p, command.Watch).?
	testing.expect(t, !watched, "choosing a folder only fills the field")

	// A cancel leaves the field as it was.
	testing.expect(t, ui.probe_click_top(p, "Choose a folder to watch"))
	q, asked = ui.probe_picking(p)
	testing.expect(t, asked, "the folder dialog opened again")
	testing.expect_value(t, q.start, "/some/dir")
	testing.expect(t, ui.probe_pick(p, ""))
	ui.probe_frame(p)
	testing.expect_value(t, ui.text_string(&s.m.watch_text), "/some/dir")

	// No dialog: the field is still there to type in.
	testing.expect(t, ui.probe_click_top(p, "Choose a folder to watch"))
	testing.expect(t, ui.probe_pick_fail(p))
	ui.probe_frame(p)
	testing.expect_value(t, ui.text_string(&s.m.watch_text), "/some/dir")
}

// The one line under the switch says how scans run, or, in its place and at its
// height, what is wrong with them: a note of how they run here, scans off with
// places watched, a licence that has ended. The line, the field under the list and the
// footer stay where they are through each of them, with no place and with one.
@(test)
a_warning_takes_the_status_line_and_moves_nothing :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p
	note := "Scheduled scans run only while ann is logged in."
	through := "Leita checks every hour and scans each place at its own pace."
	off := tr(.Scans_Off_Places)
	one := []query.Watched_Place{{place = "/project", every = .Daily}}

	monitor_answer(&s, {on = true, scheduler = "systemd"})
	ui.probe_advance(p, 30, 1.0 / 60)
	line := ui.probe_bounds(p, through)
	field := ui.probe_bounds(p, tr(.Watch_Place))
	dialog := ui.probe_bounds(p, "Monitoring")
	testing.expect(t, line.h > 0 && field.h > 0 && dialog.h > 0, "the dialog is measured")
	Case :: struct {
		said:   string,
		answer: query.Monitor_Result,
	}
	cases := [?]Case {
		{note, {on = true, scheduler = "systemd", note = note}},
		{off, {on = false, scheduler = "systemd", watched = one}},
		{note, {on = false, scheduler = "systemd", note = note, watched = one}},
		{through, {on = true, scheduler = "systemd", watched = one}},
	}
	for c in cases {
		monitor_answer(&s, c.answer)
		ui.probe_advance(p, 30, 1.0 / 60)
		testing.expectf(t, ui.probe_tagged(p, c.said), "%q is not said", c.said)
		at := ui.probe_bounds(p, c.said)
		testing.expectf(t, at.y == line.y && at.h == line.h, "%q is at %v, not in the line at %v", c.said, at, line)
		testing.expect_value(t, ui.probe_bounds(p, tr(.Watch_Place)), field)
		testing.expect_value(t, ui.probe_bounds(p, "Monitoring"), dialog)
		if c.said != through {
			testing.expectf(t, !ui.probe_tagged(p, through), "%q is said beside a warning", through)
		}
	}
	testing.expect(t, !ui.probe_tagged(p, "Turn on"), "the switch is the action, not a second button")
}

// Every state of the dialog is as tall as the others and holds its field and its
// footer where they were: with no place and with one, the warning, the refusal of a
// change, and a recorder that stopped, each in a line that holds its height.
@(test)
places_and_buttons_hold_still_through_every_state_of_the_switch :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p

	monitor_answer(&s, {on = false, scheduler = "systemd", recorder_shown = true})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Leita would check every hour and scan each place at its own pace."), "off says how often")
	// The footer's Close shares its tag with the title's, so the dialog's own
	// rect stands for the footer.
	field := ui.probe_bounds(p, tr(.Watch_Place))
	recorder := ui.probe_bounds(p, tr(.Record_Changes))
	dialog := ui.probe_bounds(p, "Monitoring")
	testing.expect(t, field.h > 0 && recorder.y > field.y, "the dialog is measured")
	still :: proc(t: ^testing.T, p: ^ui.Probe, field, recorder, dialog: ops.Rect, loc := #caller_location) {
		testing.expect_value(t, ui.probe_bounds(p, tr(.Watch_Place)), field, loc = loc)
		testing.expect_value(t, ui.probe_bounds(p, tr(.Record_Changes)), recorder, loc = loc)
		testing.expect_value(t, ui.probe_bounds(p, "Monitoring"), dialog, loc = loc)
	}

	// On: the line changes its words, not its height.
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	monitor_answer(&s, {on = true, scheduler = "systemd", changed = 1, recorder_shown = true})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Leita checks every hour and scans each place at its own pace."), "on says how often")
	still(t, p, field, recorder, dialog)

	// Refused: a toast, and the dialog does not move.
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	monitor_answer(
		&s,
		{on = true, scheduler = "systemd", changed = 2, problem = "no", recorder_shown = true},
	)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "no"), "the refusal is shown")
	still(t, p, field, recorder, dialog)

	// A recorder installed but not running: its warning shows in its line.
	monitor_answer(
		&s,
		{
			on = true,
			scheduler = "systemd",
			changed = 2,
			recorder_shown = true,
			recorder_on = true,
		},
	)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, tr(.Record_Changes_Stopped_Short)), "the stopped recorder is said")
	still(t, p, field, recorder, dialog)

	// A first place: the list has a row, and nothing moves.
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {on = true, scheduler = "systemd", recorder_shown = true, recorder_on = true, recorder_running = true, watched = watched, changed = 3})
	ui.probe_advance(p, 30, 1.0 / 60)
	still(t, p, field, recorder, dialog)
}

// hover_tip is the pointer resting on the widget tagged name, long enough for
// its tooltip to show.
@(private = "file")
hover_tip :: proc(p: ^ui.Probe, name: string) -> bool {
	at, found := ui.probe_center(p, name)
	if !found {
		return false
	}
	ui.probe_move(p, at.x, at.y)
	ui.probe_advance(p, 12, 1.0 / 60)
	return true
}

// What each switch and section does is said in a tooltip behind its info icon,
// not in a paragraph: the words are not on the dialog until the icon is
// hovered, and name the product as the other dialogs do.
@(test)
monitoring_explanations_are_tooltips_behind_info_icons :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	monitor_answer(&s, {on = true, scheduler = "systemd", recorder_shown = true})
	ui.probe_advance(p, 30, 1.0 / 60)

	Tip :: struct {
		icon, words: string,
	}
	tips := [?]Tip {
		{"About Scheduled scans", "Leita scans each place below on its schedule"},
		{"About Record changes as they happen", "On Linux, Leita can keep a log of which folders change"},
	}
	for tip in tips {
		testing.expectf(t, !ui.probe_tagged(p, tip.words), "%s is on the dialog unasked", tip.words)
		if !testing.expectf(t, ui.probe_tagged(p, tip.icon), "no %s icon", tip.icon) {continue}
		testing.expect(t, hover_tip(p, tip.icon))
		heard := false
		for tag in ui.probe_current(p).tags {
			heard ||= strings.has_prefix(tag.name, tip.words)
		}
		testing.expectf(t, heard, "hovering %s does not say %s", tip.icon, tip.words)
		ui.probe_move(p, 0, 0)
		ui.probe_advance(p, 6, 1.0 / 60)
	}
}

// The alerts dialog's caption is a tooltip behind its own icon, not a paragraph.
@(test)
alerts_editor_caption_is_a_tooltip :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {scheduler = "systemd", watched = watched})
	testing.expect(t, click_named(p, "Alerts for /project"), "the Alerts button opens the dialog")
	ui.probe_advance(p, 30, 1.0 / 60)
	caption := "Leave a box empty to skip it."
	testing.expect(t, !ui.probe_tagged(p, caption), "the caption is not drawn")
	testing.expect(t, hover_tip(p, "About Alerts"))
	heard := false
	for tag in ui.probe_current(p).tags {
		heard ||= strings.has_prefix(tag.name, caption)
	}
	testing.expect(t, heard, "the icon says it")
}

// What is sent to a webhook and where is a tooltip behind the icon of the
// webhooks, two lines, and how a server checks a request is behind the button that
// copies the secret: neither is on the dialog unasked.
@(test)
the_webhooks_explanations_are_tooltips :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p
	monitor_answer(&s, {on = true, scheduler = "systemd", webhooks = two_hooks[:1]})
	testing.expect(t, open_alerts_and_webhooks(p, true), "the webhooks are opened")
	explain := "Leita sends a scan summary"
	signing := "Each request is signed"
	testing.expect(t, !ui.probe_tagged(p, explain) && !ui.probe_tagged(p, signing), "prose is on the dialog unasked")
	for tip in ([2][2]string{{"About Webhooks", explain}, {msg.trf(current(), .Copy_Secret_Of, two_hooks[0].url), signing}}) {
		testing.expect(t, hover_tip(p, tip[0]), tip[0])
		heard := false
		for tag in ui.probe_current(p).tags {
			heard ||= strings.has_prefix(tag.name, tip[1])
		}
		testing.expectf(t, heard, "hovering %s does not say %s", tip[0], tip[1])
		ui.probe_move(p, 0, 0)
		ui.probe_advance(p, 6, 1.0 / 60)
	}
	testing.expect(t, len(tr(.Webhooks_Explain)) < 110, "the tooltip of the webhooks is two lines")
}

// The menu is still open when Monitoring's answer arrives, then closes and
// gives the keyboard back to the gear. The dialog has to end holding it.
@(test)
the_monitoring_dialog_keeps_the_keyboard_when_the_menu_closes :: proc(t: ^testing.T) {
	s: Monitor_Rig
	model_init(&s.m, "/top")
	s.m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&s.h, view, &s.m, {1920, 1080}, fonts)
	defer monitor_close(&s)
	p := &s.h.p

	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Scanning, target = "/top"},
	)
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = true})
	ui.probe_frame(p)
	testing.expect(t, ui.probe_click(p, "Menu"))
	ui.probe_advance(p, 6, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Monitoring"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, s.m.monitor_open, "Monitoring was chosen")

	testing.expect(t, ui.probe_click(p, "Menu"), "the menu opens over the unanswered dialog")
	ui.probe_advance(p, 6, 1.0 / 60)
	ui.probe_deliver(p, query.Monitor{}, query.Monitor_Result{on = false, scheduler = "systemd"})
	ui.probe_frame(p)
	testing.expect(t, ui.probe_click_top(p, "Language"), "the menu is still the one on top")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "English"))
	ui.probe_advance(p, 12, 1.0 / 60)

	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expectf(t, strings.contains(said, `dialog "Monitoring"`), "the dialog is up:\n%s", said)
	testing.expectf(
		t,
		!strings.contains(said, `button "Menu" expandable focused`),
		"the keyboard left the gear:\n%s",
		said,
	)
	// With no place watched the dialog is for one, and takes the keyboard to its field.
	testing.expect_value(t, ui.probe_focus_name(p), "Place to watch")
}

// Recovering an escaped focus must leave existing controls and their nested
// menus alone. A new answer must not reset the keyboard to the dialog's Close.
@(test)
monitoring_keeps_focus_on_its_controls_and_nested_menu :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p
	p.size = {1920, 1080}
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {scheduler = "systemd", watched = watched})
	ui.probe_advance(p, 30, 1.0 / 60)

	// The field opens holding the place scanned now; this types in an empty one.
	ui.text_set(&s.m.watch_text, "")
	testing.expect(t, ui.probe_click(p, "Place to watch"))
	ui.probe_type(p, "/next")
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect_value(t, ui.probe_focus_name(p), "Place to watch")
	testing.expect_value(t, ui.text_string(&s.m.watch_text), "/next")
	monitor_answer(&s, {scheduler = "systemd", watched = watched, changed = 1})
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect_value(t, ui.probe_focus_name(p), "Place to watch")

	testing.expect(t, ui.probe_click_top(p, "How often to scan /project"))
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Every week"), "the select's menu stays open")
	testing.expect(t, ui.probe_click_top(p, "Every week"))
	change, changed := sent(p, command.Watch).?
	testing.expect(t, changed, "a selection still changes the watched schedule")
	testing.expect_value(t, change.every, u8(query.Frequency.Weekly))
	testing.expect_value(t, command.text_of(&change.path), "/project")
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect_value(t, ui.probe_focus_name(p), "How often to scan /project")

	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect(t, !s.m.monitor_open, "Escape still closes Monitoring")
	testing.expect(t, ui.probe_click(p, "Menu"), "the gear works after the modal closes")
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect(t, s.m.settings_open)
}

// An answer between a language item's press and release opens Monitoring as
// that menu closes. Its next frame restores the gear; Monitoring must recover.
@(test)
monitoring_takes_focus_when_its_answer_arrives_as_the_language_menu_closes :: proc(t: ^testing.T) {
	s: Monitor_Rig
	model_init(&s.m, "/top")
	s.m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&s.h, view, &s.m, {1920, 1080}, fonts)
	defer monitor_close(&s)
	p := &s.h.p
	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Scanning, target = "/top"},
	)
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = true})
	ui.probe_frame(p)
	testing.expect(t, choose(p, &s.m, "Monitoring"))
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect(t, choose(p, &s.m, "Language"))
	ui.probe_advance(p, 12, 1.0 / 60)
	english, found := ui.probe_find_top(p, "English")
	if !testing.expect(t, found, "the language menu opened before the answer") {return}
	box := ops.transform_rect(english.transform, ops.shape_bounds(&p.scene, english.shape))
	at := ops.Point{box.x + box.w / 2, box.y + box.h / 2}
	ui.router_push(&p.router, {kind = .Move, pos = at})
	ui.router_push(&p.router, {kind = .Press, pos = at, button = .Left, clicks = 1})
	ui.probe_frame(p)
	ui.probe_deliver(p, query.Monitor{}, query.Monitor_Result{scheduler = "systemd"})
	ui.router_push(&p.router, {kind = .Release, pos = at, button = .Left})
	ui.probe_frame(p)
	ui.probe_advance(p, 12, 1.0 / 60)
	testing.expect(
		t,
		!s.m.settings_open && !s.m.language_open,
		"the language selection closed the menu",
	)
	testing.expect(t, s.m.monitor_open, "the answer opened Monitoring")
	testing.expect_value(t, ui.probe_focus_name(p), "Place to watch")
}

// Send test is a fixed layout while a test runs: the button keeps its label
// and box, with the spinner in the icon's place, and nothing around it moves.
@(test)
a_webhook_test_in_flight_moves_nothing :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p
	p.size = {1100, 800}
	url :: "https://hooks.example.com/leita"
	answer :: proc(s: ^Monitor_Rig, sending: bool) {
		hooks := []query.Hook{{url = url, secret = "x"}}
		monitor_answer(s, {on = true, scheduler = "systemd", recorder_shown = true, webhooks = hooks, testing = sending})
		ui.probe_advance(&s.h.p, 30, 1.0 / 60)
	}
	answer(&s, false)
	testing.expect(t, open_alerts_and_webhooks(p, true), "the webhooks are opened")
	idle_button := semantic_box(p, msg.trf(current(), .Send_Test_To, url))
	idle := [2]ops.Rect{ui.probe_bounds(p, "Webhook URL"), ui.probe_bounds(p, "Close")}
	testing.expect(t, idle_button != "", "the button is in the dump")
	for busy in ([]bool{true, false}) {
		answer(&s, busy)
		name := tr(.Webhook_Testing) if busy else msg.trf(current(), .Send_Test_To, url)
		testing.expectf(t, semantic_box(p, name) == idle_button, "busy=%v: the button moved or changed size: %q, was %q", busy, semantic_box(p, name), idle_button)
		now := [2]ops.Rect{ui.probe_bounds(p, "Webhook URL"), ui.probe_bounds(p, "Close")}
		testing.expectf(t, now == idle, "busy=%v moved the field or footer: %v, was %v", busy, now, idle)
	}
}

// places is three watched places, the first with its alerts editor to open.
@(private = "file")
three_places := [?]query.Watched_Place {
	{place = "/home/ann", every = .Daily, scanned = true, started = 1700000000, bytes = 1 << 30, seconds = 2},
	{place = "/mnt/backup", every = .Weekly, scanned = true, started = 1700000000, problem = "gone"},
	{place = "/home/ada", every = .Weekly, scanned = true, started = 1700000000, problem = "denied"},
}

@(private = "file")
two_hooks := [?]query.Hook {
	{url = "https://hooks.example.com/leita", secret = "s3cret"},
	{url = "https://b.example.com/x", secret = "y"},
}

// Six places are more than the list holds: the wheel moves its rows, and the
// switch, the heading, the field under the list, the recorder and the footer stay
// where they are, the dialog as tall as it was with none.
@(test)
only_the_list_of_places_scrolls :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	places := [?]query.Watched_Place {
		{place = "/p0", every = .Daily}, {place = "/p1", every = .Daily}, {place = "/p2", every = .Daily},
		{place = "/p3", every = .Daily}, {place = "/p4", every = .Daily}, {place = "/p5", every = .Daily},
		{place = "/p6", every = .Daily}, {place = "/p7", every = .Daily},
	}
	monitor_answer(&s, {on = true, scheduler = "systemd", recorder_shown = true})
	ui.probe_advance(p, 30, 1.0 / 60)
	empty := ui.probe_bounds(p, "Monitoring")
	monitor_answer(&s, {on = true, scheduler = "systemd", recorder_shown = true, watched = places[:], changed = 1})
	ui.probe_advance(p, 30, 1.0 / 60)

	Fixed :: struct {
		name: string,
		at:   ops.Rect,
	}
	fixed := [?]Fixed {
		{"Scheduled scans", {}}, {tr(.Watch_Place), {}}, {tr(.Record_Changes), {}},
		{"Alerts and webhooks", {}}, {"Watch", {}}, {"Monitoring", {}},
	}
	for &f in fixed {
		f.at = ui.probe_bounds(p, f.name)
		testing.expectf(t, f.at.h > 0, "%s is not drawn", f.name)
	}
	footer, _ := last_tag(p, "Close")
	testing.expect_value(t, ui.probe_bounds(p, "Monitoring"), empty)
	first := ui.probe_bounds(p, "/p0")
	last := ui.probe_bounds(p, "/p7")
	testing.expectf(t, last.y > first.y, "the rows are listed")
	list_end := ui.probe_bounds(p, tr(.Watch_Place)).y
	testing.expectf(t, last.y + last.h > list_end, "all eight rows fit in the list: nothing to scroll (%v, %v)", last, list_end)

	ui.probe_scroll_at(p, {first.x + 60, first.y + 4}, 400)
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, ui.probe_bounds(p, "/p0").y < first.y, "the wheel did not scroll the list")
	for f in fixed {
		testing.expect_value(t, ui.probe_bounds(p, f.name), f.at)
	}
	after, _ := last_tag(p, "Close")
	testing.expect_value(t, after, footer)
}

// A confirmation names the place or the webhook before it is lost: the click
// on the trash sends nothing, Cancel sends nothing, the red button sends the change.
@(test)
stopping_watching_and_removing_a_webhook_are_confirmed :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(
		&s,
		{on = true, scheduler = "systemd", watched = three_places[:2], webhooks = two_hooks[:1]},
	)
	ui.probe_advance(p, 30, 1.0 / 60)

	testing.expect(t, ui.probe_click_top(p, "Stop watching /mnt/backup"))
	ui.probe_advance(p, 30, 1.0 / 60)
	_, gone := sent(p, command.Unwatch).?
	testing.expect(t, !gone, "the click alone sends nothing")
	testing.expect(t, ui.probe_tagged(p, "Stop watching this place?"), "the question is asked")
	testing.expect(
		t,
		ui.probe_tagged(
			p,
			"/mnt/backup will no longer be scanned, and its schedule and alert limits are forgotten.",
		),
		"it names the place",
	)
	testing.expect(t, ui.probe_click_top(p, "Cancel"))
	ui.probe_advance(p, 30, 1.0 / 60)
	_, gone = sent(p, command.Unwatch).?
	testing.expect(t, !gone, "Cancel sends nothing")
	testing.expect(t, !ui.probe_tagged(p, "Stop watching this place?"), "Cancel closes it")

	testing.expect(t, ui.probe_click_top(p, "Stop watching /mnt/backup"))
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Stop watching"), "the red button")
	c, ok := sent(p, command.Unwatch).?
	testing.expect(t, ok, "confirmed, it is sent")
	testing.expect_value(t, command.text_of(&c.path), "/mnt/backup")

	// The webhook: asked, named, then removed from its own part of the dialog.
	ui.probe_advance(p, 30, 1.0 / 60)
	url :: "https://hooks.example.com/leita"
	testing.expect(t, open_alerts_and_webhooks(p, true), "the webhooks are opened")
	testing.expect(t, ui.probe_click_top(p, msg.trf(current(), .Remove_Webhook, url)))
	ui.probe_advance(p, 30, 1.0 / 60)
	_, removed := sent(p, command.Remove_Webhook).?
	testing.expect(t, !removed, "the click alone sends nothing")
	testing.expect(t, ui.probe_tagged(p, "Remove this webhook?"))
	testing.expect(
		t,
		ui.probe_tagged(p, "Alerts will no longer go to " + url + ", and its secret is deleted."),
		"it names the webhook",
	)
	testing.expect(t, ui.probe_click_top(p, "Remove"))
	hook, sent_it := sent(p, command.Remove_Webhook).?
	testing.expect(t, sent_it, "confirmed, it is sent")
	testing.expect_value(t, command.text_of(&hook.url), url)
	testing.expect_value(t, s.m.monitor_part, Monitor_Part.Webhooks)
}

// Save names the one field that does not read, marks it, takes the keyboard
// to it and says its rule; the others stay as they were.
@(test)
the_alerts_editor_marks_only_the_field_that_failed :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(&s, {scheduler = "systemd", watched = three_places[:1]})
	testing.expect(t, click_named(p, "Alerts for /home/ann"))
	ui.probe_advance(p, 30, 1.0 / 60)
	ui.text_set(&s.m.limit_warn, "80")
	ui.text_set(&s.m.limit_free, "twenty")
	ui.text_set(&s.m.limit_days, "7")
	ui.probe_advance(p, 3, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Save"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect_value(t, s.m.limits_bad, Limit_Field.Free)
	testing.expect_value(t, ui.probe_focus_name(p), tr(.Min_Free_Label))
	testing.expect(t, ui.probe_tagged(p, tr(.Limits_Size_Invalid)), "the rule of that field is said")
	testing.expect(t, !ui.probe_tagged(p, tr(.Limits_Percent_Invalid)), "not the rule of the others")
	_, saved := sent(p, command.Watch).?
	testing.expect(t, !saved, "nothing is sent")

	// Fixed, it saves; a bad percent is its own field and rule.
	ui.text_set(&s.m.limit_free, "20 GB")
	ui.text_set(&s.m.limit_fail, "101")
	ui.probe_advance(p, 3, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Save"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect_value(t, s.m.limits_bad, Limit_Field.Fail)
	testing.expect(t, ui.probe_tagged(p, tr(.Limits_Percent_Invalid)))
	ui.text_set(&s.m.limit_fail, "90")
	ui.probe_advance(p, 3, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Save"))
	c, ok := sent(p, command.Watch).?
	testing.expect(t, ok, "all read: it saves")
	testing.expect_value(t, c.warn_used, 80)
	testing.expect_value(t, c.fail_used, 90)
	testing.expect_value(t, c.full_within, 7)
	testing.expect_value(t, c.min_free, 20_000_000_000)
}

// The dialog's fields have short labels, their units being in the boxes, and the
// info icon belongs to the dialog's caption: it sits beside the checkbox that
// ends the fields, under them.
@(test)
the_alerts_dialog_is_headed_and_its_labels_are_short :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(&s, {scheduler = "systemd", watched = three_places[:1]})
	testing.expect(t, click_named(p, "Alerts for /home/ann"))
	ui.probe_advance(p, 30, 1.0 / 60)
	icon := ui.probe_bounds(p, "About Alerts")
	warn := ui.probe_bounds(p, tr(.Warn_Used_Label))
	growth := ui.probe_bounds(p, tr(.Growth_Label))
	testing.expect(t, icon.h > 0 && warn.h > 0 && growth.h > 0, "the dialog is drawn")
	testing.expectf(t, icon.y + icon.h > warn.y + warn.h, "the icon at %v is not under the fields at %v", icon.y, warn.y)
	testing.expectf(t, icon.x > growth.x, "the icon is beside the checkbox")
	testing.expect(t, ui.probe_tagged(p, "/home/ann"), "the dialog names its place")
	for label in ([]msg.Msg{.Warn_Used_Label, .Fail_Used_Label, .Min_Free_Label, .Full_Within_Label}) {
		testing.expectf(t, len(tr(label)) <= 32, "%q is not short", tr(label))
	}
}

// A scan that failed is drawn in the danger colour, one that did not in the muted one.
@(test)
a_failed_last_scan_is_marked_as_failed :: proc(t: ^testing.T) {
	testing.expect(t, run_failed(three_places[1]))
	testing.expect(t, run_failed(three_places[2]))
	testing.expect(t, !run_failed(three_places[0]))
	testing.expect(t, !run_failed({place = "/new", problem = "left over"}), "not scanned is not failed")
}

// Copying a secret says so, in a toast; the secret is on the clipboard.
@(test)
copying_a_secret_says_so :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(&s, {on = true, scheduler = "systemd", webhooks = two_hooks[:1]})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, open_alerts_and_webhooks(p, true), "the webhooks are opened")
	testing.expect(t, !ui.probe_tagged(p, tr(.Secret_Copied)))
	testing.expect(t, ui.probe_click_top(p, msg.trf(current(), .Copy_Secret_Of, two_hooks[0].url)))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect_value(t, ui.probe_clipboard(p), "s3cret")
	testing.expect(t, ui.probe_tagged(p, tr(.Secret_Copied)), "the copy is confirmed")
}

// disabled_in is whether the semantics name the control as disabled.
@(private = "file")
disabled_in :: proc(said, kind, name: string) -> bool {
	at := strings.index(said, fmt.tprintf("%s %q", kind, name))
	if at < 0 {
		return false
	}
	line := said[at:]
	if nl := strings.index(line, "\n"); nl >= 0 {
		line = line[:nl]
	}
	return strings.contains(line, " disabled")
}

// A locked dialog is one warning in the status line, with the way out beside the
// switch: Buy, a secondary button, opens the shop as Licence's does. A note of how
// scans run is not a second warning, and every control that would change
// something is disabled, the webhooks' too.
@(test)
a_locked_monitoring_dialog_offers_buy_and_one_warning :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true})
	note := "Scans run only while ann is logged in."
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {on = false, scheduler = "systemd", note = note, watched = watched, webhooks = two_hooks[:1]})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, tr(.Monitoring_Locked_Short)), "the dialog is locked")
	testing.expect(t, !ui.probe_tagged(p, note), "the note is not a second warning")
	testing.expect(t, !ui.probe_tagged(p, tr(.Scans_Off_Places)), "the off-warning is not a second warning")
	testing.expect_value(t, ui.probe_opened_url(p), "")
	testing.expect(t, ui.probe_click_top(p, tr(.Buy_Licence)), "Buy is offered")
	ui.probe_frame(p)
	testing.expect_value(t, ui.probe_opened_url(p), BUY_URL)

	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, disabled_in(said, "text field", "Place to watch"), "the field is disabled")
	testing.expect(t, disabled_in(said, "button", "Watch"), "Watch is disabled")
	testing.expect(t, disabled_in(said, "combo box", "How often to scan /project"), "the schedule is disabled")
	testing.expect(t, disabled_in(said, "button", "Alerts for /project"), "the alerts are disabled")
	testing.expect(t, disabled_in(said, "switch", "Scheduled scans"), "the switch is disabled")
	testing.expect(t, !disabled_in(said, "button", "Stop watching /project"), "a place can still be removed")
	testing.expect(t, open_alerts_and_webhooks(p, true), "the webhooks are opened")
	said = ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, disabled_in(said, "text field", "Webhook URL"), "the webhook field is disabled")
	testing.expect(t, disabled_in(said, "checkbox", tr(.Webhook_Paths)), "Include folder paths is disabled")
	testing.expect(t, disabled_in(said, "button", msg.trf(current(), .Send_Test_To, two_hooks[0].url)), "Send test is disabled")
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 20, 1.0 / 60)

	// Locked but running, the licence is still the warning, and the switch can turn it off.
	monitor_answer(&s, {on = true, scheduler = "systemd", note = note, changed = 1})
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, tr(.Monitoring_Locked_Short)), "still locked")
	said = ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, !disabled_in(said, "switch", "Scheduled scans"), "a running monitor can be turned off")
}

// Before an evaluation is stored the dialog stays usable. Turning scans on is
// the explicit Pro action; the host starts the evaluation from that command.
@(test)
a_monitoring_dialog_stays_usable_before_the_evaluation_starts :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = false})
	monitor_answer(&s, {on = false, scheduler = "systemd"})
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, tr(.Monitoring_Locked_Short)), "a fresh evaluation is not over")
	testing.expect(t, !s.m.licence_open)
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, !disabled_in(said, "switch", "Scheduled scans"), "the switch can start monitoring")
}

// The field starts with the place scanned now, unless the dialog is locked: its
// disabled field would hold a hint-grey place nobody typed.
@(test)
the_watch_field_is_prefilled_only_when_it_can_be_used :: proc(t: ^testing.T) {
	for locked in ([]bool{false, true}) {
		s: Monitor_Rig
		model_init(&s.m, "/top")
		s.m.settings_read = true
		fonts := []ops.Font_Ref {
			{0, ui.default_font(), 400},
			{1, ui.default_font(), 500},
			{2, ui.default_font(), 600},
			{3, ui.default_font(), 400},
		}
		render.headless_init(&s.h, view, &s.m, {1000, 700}, fonts)
		p := &s.h.p
		ui.probe_deliver(p, query.Progress{}, query.Progress_Result{generation = 1, state = .Scanning, target = "/top"})
		ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = !locked, trial_begun = locked})
		ui.probe_advance(p, 3, 1.0 / 60)
		monitor_show(&s.m, &query.Progress_Result{target = "/top"})
		monitor_answer(&s, {on = false, scheduler = "systemd"})
		ui.probe_advance(p, 10, 1.0 / 60)
		want := "" if locked else "/top"
		testing.expectf(t, ui.text_string(&s.m.watch_text) == want, "locked=%v: the field holds %q", locked, ui.text_string(&s.m.watch_text))
		monitor_close(&s)
	}
}

// A refusal is a toast, not a line: with the recorder offered or not, the
// places below stay where they were, and no slot is held open for it.
@(test)
a_refusal_is_a_toast_and_moves_nothing :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(&s, {on = false, scheduler = "systemd", watched = three_places[:1]})
	ui.probe_advance(p, 30, 1.0 / 60)
	switch_line := ui.probe_bounds(p, tr(.Scheduled_Scans))
	places := ui.probe_bounds(p, "Watched places (1)")
	// The warning that scans are off is the status line's: no slot besides it.
	testing.expectf(
		t,
		places.y - (switch_line.y + switch_line.h) < 40,
		"the places are %v under the switch's label: a slot is held open",
		places.y - (switch_line.y + switch_line.h),
	)
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	monitor_answer(&s, {on = false, scheduler = "systemd", watched = three_places[:1], changed = 1, problem = "no cron"})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "no cron"), "the refusal is said")
	testing.expect_value(t, ui.probe_bounds(p, "Watched places (1)"), places)
}

// The line under the switch says how often scans run without naming the timer,
// so it does not contradict a place's "Every day"; the system's scheduler is in
// the tooltip behind the info icon.
@(test)
the_scheduler_line_leaves_the_timer_to_the_tooltip :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	monitor_answer(&s, {on = true, scheduler = "systemd user timer leita-monitor.timer"})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Leita checks every hour and scans each place at its own pace."))
	testing.expect(t, !ui.probe_tagged(p, "leita-monitor.timer"), "the timer is not on the dialog")
	testing.expect(t, hover_tip(p, "About Scheduled scans"))
	heard := false
	for tag in ui.probe_current(p).tags {
		heard ||= strings.contains(tag.name, "Run every hour by the systemd user timer leita-monitor.timer.")
	}
	testing.expect(t, heard, "the tooltip names the timer")
}

// A watched place with scheduled scans off is warned of, in the status line under
// the switch, which is the way to turn them on: the warning leaves when they
// are on, and nothing moves.
@(test)
a_watched_place_with_scans_off_is_warned_of_in_the_status_line :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	warning := "Scheduled scans are off, so watched places are not scanned."

	monitor_answer(&s, {on = false, scheduler = "systemd"})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, warning), "no place is watched: nothing to warn of")

	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {on = false, scheduler = "systemd", watched = watched})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, warning), "a place with a frequency and the switch off")
	testing.expect(t, !ui.probe_tagged(p, "Turn on"), "no second button for the switch")
	field := ui.probe_bounds(p, tr(.Watch_Place))
	dialog := ui.probe_bounds(p, "Monitoring")
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"), "the switch is the action")
	c, ok := sent(p, command.Monitoring).?
	testing.expect(t, ok && c.on, "turns scheduled scans on")
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect_value(t, say_switch(p), "On")
	testing.expect(t, !ui.probe_tagged(p, warning), "the warning goes at once")
	testing.expect_value(t, ui.probe_bounds(p, tr(.Watch_Place)), field)
	testing.expect_value(t, ui.probe_bounds(p, "Monitoring"), dialog)
	monitor_answer(&s, {on = true, scheduler = "systemd", watched = watched, changed = 1})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, warning), "and stays gone")
}

// Warn and Alert are told apart in the caption behind the editor's icon.
@(test)
the_alerts_caption_says_what_warn_and_alert_are :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {scheduler = "systemd", watched = watched})
	testing.expect(t, click_named(p, "Alerts for /project"))
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, hover_tip(p, "About Alerts"))
	heard := false
	for tag in ui.probe_current(p).tags {
		heard ||= strings.contains(tag.name, "Warn is an early notice") && strings.contains(tag.name, "Alert is the limit")
	}
	testing.expect(t, heard, "the icon tells Warn from Alert")
}

// Saving the alerts editor says so once the host has kept it, and says nothing
// when the host refuses.
@(test)
saving_the_alerts_editor_is_confirmed_by_a_toast :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(&s, {scheduler = "systemd", watched = three_places[:1]})
	testing.expect(t, click_named(p, "Alerts for /home/ann"))
	ui.probe_advance(p, 30, 1.0 / 60)
	ui.text_set(&s.m.limit_fail, "90")
	ui.probe_advance(p, 3, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Save"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, "Alerts saved"), "not before the host has kept it")
	monitor_answer(&s, {scheduler = "systemd", watched = three_places[:1], changed = 1})
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Alerts saved"), "kept: the toast says so")

	// A refusal is the error toast alone.
	testing.expect(t, click_named(p, "Alerts for /home/ann"))
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Save"))
	ui.probe_advance(p, 3, 1.0 / 60)
	monitor_answer(&s, {scheduler = "systemd", watched = three_places[:1], changed = 2, problem = "no"})
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "no"))
	testing.expect_value(t, s.m.limits_saving, false)
}

// has_tag_containing is whether any tag drawn has text in it.
@(private = "file")
has_tag_containing :: proc(p: ^ui.Probe, words: string) -> bool {
	for tag in ui.probe_current(p).tags {
		if strings.contains(tag.name, words) {
			return true
		}
	}
	return false
}

// The Alerts button opens a dialog of its own with the six alerts, Cancel and
// Save, Save the one Primary; Save sends the change and closes it, and the place's
// row says what it is now alerted at. Escape, or Cancel, goes back to Monitoring.
@(test)
the_alerts_dialog_saves_and_the_row_shows_the_thresholds :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	new_place := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {scheduler = "systemd", watched = new_place})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Not scanned yet"), "no place alerts yet: the row says nothing of them")

	testing.expect(t, click_named(p, "Alerts for /project"))
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, s.m.limits_open, "the dialog is open")
	testing.expect(t, ui.probe_tagged(p, tr(.Warn_Used_Label)), "its fields are drawn")
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, `dialog "Alerts"`), said)
	testing.expect_value(t, ui.probe_focus_name(p), tr(.Warn_Used_Label))

	// Escape closes it and leaves Monitoring.
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, !s.m.limits_open && s.m.monitor_open, "Escape goes back to Monitoring")
	_, saved := sent(p, command.Watch).?
	testing.expect(t, !saved, "Escape sends nothing")

	// Cancel does as much.
	testing.expect(t, click_named(p, "Alerts for /project"))
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Cancel"))
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, !s.m.limits_open && s.m.monitor_open, "Cancel goes back to Monitoring")

	// Save sends the six, closes, and once the host has kept them the row says so.
	testing.expect(t, click_named(p, "Alerts for /project"))
	ui.probe_advance(p, 30, 1.0 / 60)
	ui.text_set(&s.m.limit_warn, "80")
	ui.text_set(&s.m.limit_fail, "95")
	ui.probe_advance(p, 3, 1.0 / 60)
	testing.expect(t, s.m.limits_open, "the dialog is open again")
	testing.expect_value(t, ui.text_string(&s.m.limit_warn), "80")
	testing.expect(t, ui.probe_click_top(p, "Save"))
	c, ok := sent(p, command.Watch).?
	testing.expect(t, ok, "Save sends the change")
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect_value(t, c.warn_used, 80)
	testing.expect_value(t, c.fail_used, 95)
	testing.expect(t, !s.m.limits_open && s.m.monitor_open, "Save goes back to Monitoring")
	kept := []query.Watched_Place{{place = "/project", every = .Daily, warn_used = 80, fail_used = 95}}
	monitor_answer(&s, {scheduler = "systemd", watched = kept, changed = 1})
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Alerts saved"), "the toast says so")
	testing.expect(t, has_tag_containing(p, "Not scanned yet · Alerts 80% / 95%"), "the row shows the thresholds")
}

// Alerts and webhooks are one button on the heading of the places, and a dialog
// of two parts, one at a time: the alerts raised, and the webhooks. Escape goes back.
@(test)
alerts_and_webhooks_open_in_a_dialog_of_their_own :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	alerts := []query.Raised_Alert{{raised = 1700000000, text = "/mnt/backup is 91% used"}}
	monitor_answer(&s, {on = true, scheduler = "systemd", alerts = alerts, webhooks = two_hooks[:1]})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, "/mnt/backup is 91% used"), "the alerts are not on Monitoring")
	testing.expect(t, !ui.probe_tagged(p, "Webhook URL"), "nor is the webhooks' field")

	testing.expect(t, open_alerts_and_webhooks(p))
	testing.expect(t, s.m.hooks_open, "the dialog is open")
	testing.expect(t, ui.probe_tagged(p, "/mnt/backup is 91% used"), "the alerts are its first part")
	testing.expect(t, !ui.probe_tagged(p, "Webhook URL"), "the webhooks are the second")
	testing.expect(t, ui.probe_click_top(p, "Webhooks"))
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Webhook URL"), "the webhooks' field")
	testing.expect(t, ui.probe_tagged(p, two_hooks[0].url), "the webhook is listed")
	testing.expect(t, !ui.probe_tagged(p, "/mnt/backup is 91% used"), "the alerts are not")
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, !s.m.hooks_open && s.m.monitor_open, "Escape goes back to Monitoring")

	// No alerts says so, in the list's place.
	monitor_answer(&s, {on = true, scheduler = "systemd", changed = 1})
	testing.expect(t, open_alerts_and_webhooks(p))
	testing.expect(t, ui.probe_click_top(p, "Recent alerts"))
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, tr(.Alerts_None)), "an empty list says so")
}

// The keyboard starts in the field when no place is watched, otherwise on the
// dialog's first control.
@(test)
the_keyboard_starts_in_the_field_with_no_place :: proc(t: ^testing.T) {
	for places in ([]int{0, 1}) {
		s: Monitor_Rig
		monitor_open(&s)
		defer monitor_close(&s)

		p := &s.h.p
		s.m.monitor_open = false
		ui.probe_advance(p, 5, 1.0 / 60)
		s.m.monitor_open = true
		s.m.monitor_drawn = false
		watched := three_places[:places]
		monitor_answer(&s, {on = true, scheduler = "systemd", watched = watched})
		ui.probe_advance(p, 20, 1.0 / 60)
		want := "Place to watch" if places == 0 else "Close"
		testing.expect_value(t, ui.probe_focus_name(p), want)
	}
}

// Tab reaches every control of the dialog, in an order that follows the page,
// and comes round again: nothing is out of the tab order, and nothing that
// is on the page is out of reach.
@(test)
tab_reaches_every_control :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {on = true, scheduler = "systemd", recorder_shown = true, watched = watched})
	ui.probe_advance(p, 20, 1.0 / 60)
	ui.text_set(&s.m.watch_text, "/top")
	ui.probe_advance(p, 3, 1.0 / 60)

	seen := make(map[string]bool, 16, context.temp_allocator)
	for _ in 0 ..< 40 {
		ui.probe_key(p, .Tab)
		ui.probe_advance(p, 2, 1.0 / 60)
		seen[strings.clone(ui.probe_focus_name(p), context.temp_allocator)] = true
	}
	for name in ([]string {
			"Close",
			"About Scheduled scans",
			"Scheduled scans",
			"Alerts and webhooks",
			"How often to scan /project",
			"Alerts", // the button, named for its place by the semantics
			"Stop watching /project",
			"Place to watch",
			"Choose a folder to watch",
			"Watch",
			"About Record changes as they happen",
			"Record changes as they happen",
		}) {
		testing.expectf(t, seen[name], "Tab does not reach %q: reached %v", name, seen)
	}
}

// Tab in a sub-dialog reaches every one of its controls, and Escape goes back to
// the Monitoring dialog with the keyboard on the button that opened it.
@(test)
a_sub_dialog_traps_the_keyboard_and_escape_returns :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {on = true, scheduler = "systemd", watched = watched})
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, click_named(p, "Alerts for /project"))
	ui.probe_advance(p, 30, 1.0 / 60)
	seen := make(map[string]bool, 16, context.temp_allocator)
	for _ in 0 ..< 24 {
		ui.probe_key(p, .Tab)
		ui.probe_advance(p, 2, 1.0 / 60)
		seen[strings.clone(ui.probe_focus_name(p), context.temp_allocator)] = true
	}
	for name in ([]string{tr(.Warn_Used_Label), tr(.Fail_Used_Label), tr(.Min_Free_Label), tr(.Full_Within_Label), tr(.Growth_Label), "About Alerts", "Cancel", "Save", "Close"}) {
		testing.expectf(t, seen[name], "Tab does not reach %q in the alerts dialog: reached %v", name, seen)
	}
	testing.expect(t, !seen["Scheduled scans"] && !seen["Place to watch"], "the keyboard left the dialog")
	ui.probe_key(p, .Escape)
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, s.m.monitor_open && !s.m.limits_open, "back at Monitoring")
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, `dialog "Monitoring"`) && !strings.contains(said, `dialog "Alerts"`), said)
	// The keyboard is on the dialog, where it was when the Alerts button was pressed.
	name := ui.probe_focus_name(p)
	testing.expectf(t, name == "Alerts" || name == "Close", "the keyboard is on %q", name)
}
