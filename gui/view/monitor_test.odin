package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import tok "jm:ui/primer/tokens"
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
	stopped :=
		"The recorder is installed but not running: " +
		"systemctl status leita-journal.service says why."
	testing.expect(t, ui.probe_tagged(p, stopped), "a recorder not running is not said")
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

// The note of how scans will run sits above the switch, so turning scans on,
// which adds the line of where they run, moves nothing above that line.
@(test)
monitoring_note_holds_still_as_scans_turn_on :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)
	p := &s.h.p
	note := "Scans run only while ann is logged in."

	monitor_answer(&s, {on = false, scheduler = "systemd", note = note})
	ui.probe_advance(p, 30, 1.0 / 60)
	before := ui.probe_bounds(p, note)
	switch_before := ui.probe_bounds(p, "Scheduled scans")
	monitor_answer(&s, {on = true, scheduler = "systemd", note = note})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(p, "Leita checks every hour and scans each place at its own pace."),
		"how often scans run shows",
	)
	testing.expect_value(t, ui.probe_bounds(p, note), before)
	testing.expect_value(t, ui.probe_bounds(p, "Scheduled scans"), switch_before)
}

// What sits under the switch comes and goes, where scans run, the refusal of a
// change, a recorder that stopped, each in a slot that holds its height: the
// places and the dialog's buttons stay where they were through every state.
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
	// rect stands for the footer: it is as tall as the content above the buttons.
	places := ui.probe_bounds(p, "Watched places")
	alerts := ui.probe_bounds(p, "Recent alerts")
	dialog := ui.probe_bounds(p, "Monitoring")
	testing.expect(t, places.h > 0 && alerts.y > places.y, "the dialog is measured")
	still :: proc(t: ^testing.T, p: ^ui.Probe, places, alerts, dialog: ops.Rect, loc := #caller_location) {
		testing.expect_value(t, ui.probe_bounds(p, "Watched places"), places, loc = loc)
		testing.expect_value(t, ui.probe_bounds(p, "Recent alerts"), alerts, loc = loc)
		testing.expect_value(t, ui.probe_bounds(p, "Monitoring"), dialog, loc = loc)
	}

	// On: the line changes its words, not its height.
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	monitor_answer(&s, {on = true, scheduler = "systemd", changed = 1, recorder_shown = true})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Leita checks every hour and scans each place at its own pace."), "on says how often")
	still(t, p, places, alerts, dialog)

	// Refused: the problem shows in its slot.
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	monitor_answer(
		&s,
		{on = true, scheduler = "systemd", changed = 2, problem = "no", recorder_shown = true},
	)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "no"), "the refusal is shown")
	still(t, p, places, alerts, dialog)

	// A recorder installed but not running: its warning shows in its slot.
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
	stopped :=
		"The recorder is installed but not running: " +
		"systemctl status leita-journal.service says why."
	testing.expect(t, ui.probe_tagged(p, stopped), "the stopped recorder is said")
	still(t, p, places, alerts, dialog)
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
		{"About Webhooks", "Leita sends each new alert"},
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

// The alerts editor's caption is a tooltip behind its own icon, and the editor
// has no title that repeats its place's bell.
@(test)
alerts_editor_caption_is_a_tooltip :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	watched := []query.Watched_Place{{place = "/project", every = .Daily}}
	monitor_answer(&s, {scheduler = "systemd", watched = watched})
	testing.expect(t, ui.probe_click_top(p, "Alerts for /project"), "the bell opens the editor")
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

// The common state, a watched place with a webhook and an alert on a Linux host,
// fits the 1100 by 800 window without scrolling: the webhook's field, the last
// thing in the dialog, ends above the footer.
@(test)
monitoring_common_state_fits_without_scrolling :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	watched := []query.Watched_Place {
		{place = "/home/ann", every = .Daily, scanned = true, started = 1700000000, bytes = 1 << 30, seconds = 2},
		{place = "/mnt/backup", every = .Weekly, scanned = true, started = 1700000000, problem = "gone"},
	}
	alerts := []query.Raised_Alert{{raised = 1700000000, text = "/mnt/backup is 91% used"}}
	hooks := []query.Hook{{url = "https://hooks.example.com/leita", secret = "x"}}
	monitor_answer(
		&s,
		{
			on = true,
			scheduler = "systemd",
			recorder_shown = true,
			watched = watched,
			alerts = alerts,
			webhooks = hooks,
		},
	)
	ui.probe_advance(p, 30, 1.0 / 60)
	field, has_field := last_tag(p, "Webhook URL")
	footer, has_footer := last_tag(p, "Close")
	if !testing.expect(t, has_field && has_footer, "the field and the footer are drawn") {return}
	testing.expectf(
		t,
		field.y + field.h <= footer.y,
		"the webhook field ends at %v, under the footer at %v",
		field.y + field.h,
		footer.y,
	)
	dialog := ui.probe_bounds(p, "Monitoring")
	testing.expectf(t, dialog.y + dialog.h <= 800, "the dialog runs to %v, past the window", dialog.y + dialog.h)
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
	testing.expectf(
		t,
		strings.contains(said, `button "Close" focused`),
		"the dialog took it:\n%s",
		said,
	)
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
	testing.expect_value(t, ui.probe_focus_name(p), "Close")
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

// The dialog with three places, two webhooks and the alerts editor open is
// taller than the window: it stays inside it, the body scrolls with the wheel,
// and the footer stays where it is, its Close button on the window.
@(test)
a_tall_monitoring_dialog_scrolls_inside_the_window :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(
		&s,
		{
			on = true,
			scheduler = "systemd",
			recorder_shown = true,
			watched = three_places[:],
			webhooks = two_hooks[:],
		},
	)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Alerts for /home/ann"), "the bell opens the editor")
	ui.probe_advance(p, 30, 1.0 / 60)

	// The footer's Close is the last one drawn; the title's × shares its tag.
	footer, has := last_tag(p, "Close")
	if !testing.expect(t, has, "the footer is drawn") {return}
	dialog := ui.probe_bounds(p, "Monitoring")
	testing.expectf(t, footer.y + footer.h <= 800, "Close ends at %v, past the window", footer.y + footer.h)
	testing.expectf(t, dialog.y + dialog.h <= 800, "the dialog ends at %v", dialog.y + dialog.h)
	webhooks := ui.probe_bounds(p, "Webhooks")
	testing.expectf(
		t,
		webhooks.y + webhooks.h > footer.y,
		"the webhooks at %v end above the footer at %v: nothing needs scrolling",
		webhooks.y,
		footer.y,
	)

	// The wheel moves the body, over the dialog, and the footer stays.
	places := ui.probe_bounds(p, "Watched places")
	ui.probe_scroll_at(p, {550, 400}, 600)
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expectf(
		t,
		ui.probe_bounds(p, "Watched places").y < places.y,
		"the wheel did not scroll the body: still at %v",
		places.y,
	)
	after, _ := last_tag(p, "Close")
	testing.expect_value(t, after, footer)
	testing.expect_value(t, ui.probe_bounds(p, "Monitoring"), dialog)
	// Scrolled to the end, the last webhook's field is reachable above the footer.
	ui.probe_scroll_at(p, {550, 400}, 2000)
	ui.probe_advance(p, 30, 1.0 / 60)
	field, _ := last_tag(p, "Webhook URL")
	testing.expectf(t, field.y + field.h <= footer.y, "the webhook field is cut off at %v", field.y + field.h)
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
	testing.expect(t, ui.probe_click_top(p, "Alerts for /home/ann"))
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

// The editor's fields have short labels, their units being in the boxes, and the
// info icon belongs to the editor: it sits over the fields, not on the checkbox.
@(test)
the_alerts_editor_is_headed_and_its_labels_are_short :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	p.size = {1100, 800}
	monitor_answer(&s, {scheduler = "systemd", watched = three_places[:1]})
	testing.expect(t, ui.probe_click_top(p, "Alerts for /home/ann"))
	ui.probe_advance(p, 30, 1.0 / 60)
	icon := ui.probe_bounds(p, "About Alerts")
	warn := ui.probe_bounds(p, tr(.Warn_Used_Label))
	growth := ui.probe_bounds(p, tr(.Growth_Label))
	testing.expect(t, icon.h > 0 && warn.h > 0 && growth.h > 0, "the editor is drawn")
	testing.expectf(t, icon.y + icon.h <= warn.y, "the icon at %v is not over the fields at %v", icon.y, warn.y)
	testing.expectf(t, growth.y > icon.y + icon.h, "the checkbox is beside the icon")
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
	testing.expect(t, !ui.probe_tagged(p, tr(.Secret_Copied)))
	testing.expect(t, ui.probe_click_top(p, msg.trf(current(), .Copy_Secret_Of, two_hooks[0].url)))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect_value(t, ui.probe_clipboard(p), "s3cret")
	testing.expect(t, ui.probe_tagged(p, tr(.Secret_Copied)), "the copy is confirmed")
}

// A locked dialog is one warning with the way out beside it: Buy opens the
// shop as Licence's does. With scans off, the note of how they would run, which
// they cannot, is not a second warning.
@(test)
a_locked_monitoring_dialog_offers_buy_and_one_warning :: proc(t: ^testing.T) {
	s: Monitor_Rig
	monitor_open(&s)
	defer monitor_close(&s)

	p := &s.h.p
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{})
	note := "Scans run only while ann is logged in."
	monitor_answer(&s, {on = false, scheduler = "systemd", note = note})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, tr(.Monitoring_Locked)), "the dialog is locked")
	testing.expect(t, !ui.probe_tagged(p, note), "scans off and locked: the note is not a second warning")
	testing.expect_value(t, ui.probe_opened_url(p), "")
	testing.expect(t, ui.probe_click_top(p, tr(.Buy_Licence)), "Buy is offered")
	ui.probe_frame(p)
	testing.expect_value(t, ui.probe_opened_url(p), BUY_URL)

	// Locked but running, the note is state of the running scans.
	monitor_answer(&s, {on = true, scheduler = "systemd", note = note, changed = 1})
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, note), "scans on: the note stays")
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
		ui.probe_deliver(p, query.Licence{}, query.Licence_Result{unlocked = !locked})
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
	places := ui.probe_bounds(p, "Watched places")
	// The warning that scans are off takes its own slot, held whether it shows or not.
	testing.expectf(
		t,
		places.y - (switch_line.y + switch_line.h) < 60 + tok.CONTROL_SMALL_SIZE + 12,
		"the places are %v under the switch's label: a slot is held open",
		places.y - (switch_line.y + switch_line.h),
	)
	testing.expect(t, ui.probe_click_top(p, "Scheduled scans"))
	monitor_answer(&s, {on = false, scheduler = "systemd", watched = three_places[:1], changed = 1, problem = "no cron"})
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "no cron"), "the refusal is said")
	testing.expect_value(t, ui.probe_bounds(p, "Watched places"), places)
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

// A watched place with scheduled scans off is warned of, with the way to turn
// them on; the warning leaves when they are on, and nothing below it moves.
@(test)
a_watched_place_with_scans_off_is_warned_of_with_a_turn_on :: proc(t: ^testing.T) {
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
	places := ui.probe_bounds(p, "Watched places")
	alerts := ui.probe_bounds(p, "Recent alerts")
	testing.expect(t, ui.probe_click_top(p, "Turn on"), "the warning's action")
	c, ok := sent(p, command.Monitoring).?
	testing.expect(t, ok && c.on, "turns scheduled scans on")
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect_value(t, say_switch(p), "On")
	testing.expect(t, !ui.probe_tagged(p, warning), "the warning goes at once")
	testing.expect_value(t, ui.probe_bounds(p, "Watched places"), places)
	testing.expect_value(t, ui.probe_bounds(p, "Recent alerts"), alerts)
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
	testing.expect(t, ui.probe_click_top(p, "Alerts for /project"))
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
	testing.expect(t, ui.probe_click_top(p, "Alerts for /home/ann"))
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
	testing.expect(t, ui.probe_click_top(p, "Alerts for /home/ann"))
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(p, "Save"))
	ui.probe_advance(p, 3, 1.0 / 60)
	monitor_answer(&s, {scheduler = "systemd", watched = three_places[:1], changed = 2, problem = "no"})
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "no"))
	testing.expect_value(t, s.m.limits_saving, false)
}
