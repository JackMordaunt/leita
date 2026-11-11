package leita_view

import "core:fmt"
import "core:strconv"
import "core:strings"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/primer"
import tok "jm:ui/primer/tokens"

import "../../human"
import "../../version"
import "../command"
import "../msg"
import "../query"

/*
Monitoring, a Pro feature. Monitoring in the settings menu opens a dialog with one switch,
Scheduled scans, that hands the monitor to the system's scheduler or takes it
back, then the places watched, each with how often it is scanned and how its
last scan went, and a field to watch another, which opens holding the place
scanned now. Once the Pro evaluation is over without a licence, the dialog says
so and only lets monitoring be turned off and places removed.

On Linux a second switch, Record changes as they happen, turns the recorder of
changes on or off (package journal). It is not Pro: it makes every
scan of a place read before faster, monitored or not.
*/

// monitor_show opens the Monitoring dialog. Its field holds the place scanned
// now unless something is typed there: monitor_dialog fills it, once it knows
// whether the field is usable, since a locked dialog's disabled field with a
// place in it reads as a hint.
@(private)
monitor_show :: proc(m: ^Model, _: ^query.Progress_Result) {
	m.monitor_open = true
	m.monitor_answered = false
}

// Limit_Field is a field of the alerts editor, for which one failed to read.
Limit_Field :: enum u8 {
	None,
	Warn,
	Fail,
	Free,
	Days,
}

// Monitor_Ask_Kind is what a confirmation of Monitor_Ask asks about.
Monitor_Ask_Kind :: enum u8 {
	Unwatch,
	Remove_Hook,
}

// Monitor_Ask is a change the dialog asks to be confirmed before it sends it,
// one that loses what cannot be typed back: a place's schedule and limits, a
// webhook's secret.
Monitor_Ask :: struct {
	open:   bool,
	kind:   Monitor_Ask_Kind,
	target: string, // the place or the webhook's url
}

// monitor_ask opens the confirmation of kind, naming target.
@(private)
monitor_ask :: proc(m: ^Model, kind: Monitor_Ask_Kind, target: string) {
	delete(m.ask.target)
	m.ask = {
		open   = true,
		kind   = kind,
		target = strings.clone(target),
	}
}

// EVERY_WORDS name each schedule, in query.Frequency's order, which is the select's.
@(private, rodata)
EVERY_WORDS := [query.Frequency]msg.Msg {
	.Hourly = .Every_Hourly,
	.Daily  = .Every_Daily,
	.Weekly = .Every_Weekly,
}

// monitor_dialog is the Monitoring dialog, while it is open.
@(private)
monitor_dialog :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if !m.monitor_open {
		m.monitor_drawn = false
		return
	}
	r, _ := ui.need(gtx, query.Monitor{}, query.Monitor_Result)
	if r == nil {
		return
	}
	if sent, ok := m.monitor_sent.?; ok && r.changed != sent {
		m.monitor_sent = nil
		m.monitor_want = nil
		m.recorder_want = nil
		m.monitor_answered = true
		// A refusal is a toast, not a line of the dialog: a line that comes and
		// goes holds a slot open, and leaves a gap where it is not. The webhooks
		// show theirs beneath them.
		if r.problem != "" && m.monitor_part != .Webhooks {
			primer.toast_push(&m.toasts, safe(gtx, r.problem), .Error)
		}
		if r.problem == "" && m.limits_saving {
			primer.toast_push(&m.toasts, tr(.Limits_Saved), .Success)
		}
		m.limits_saving = false
		if r.problem == "" {
			ui.text_set(&m.watch_text, "")
			ui.text_set(&m.hook_text, "")
			m.hook_paths = false
		}
	}
	// The menu gives the keyboard back to the gear the frame after it
	// closes, and a dialog asks for focus only on the frame it first
	// draws. Drawn under a menu that is still open, that ask is spent
	// by the time the gear takes the keyboard back.
	if m.settings_open && !m.monitor_drawn {
		return
	}
	if !m.monitor_drawn && ui.text_string(&m.watch_text) == "" && unlocked(gtx, m) {
		prog, _ := ui.need(gtx, query.Progress{}, query.Progress_Result)
		if prog != nil {
			ui.text_set(&m.watch_text, prog.target)
		}
	}
	close := false
	buttons := [1]primer.Dialog_Button{{content = tr(.Close), clicked = &close}}
	// The dialog hangs from the top, not the middle: its content grows and
	// shrinks with each answer, and a centred dialog would move all of it,
	// above the change as well as below, by half of each.
	dl := primer.dialog_open(
		gtx,
		&m.monitor_open,
		tr(.Monitoring),
		footer = buttons[:],
		width = .XLarge,
		align = .Top,
		narrow = .Fullscreen,
	)
	if !dl.visible {
		return
	}
	m.monitor_drawn = true
	if !focus_within(gtx, dl.id) {
		ui.focus_first(gtx, dl.id)
	}
	monitor_body(gtx, m, r)
	primer.dialog_close(&dl)
	if close {
		m.monitor_open = false
	}
	monitor_confirm(gtx, m, r)
}

// monitor_confirm asks, naming it, before a place stops being watched or a
// webhook is removed: either loses what the person cannot get back by a click.
@(private)
monitor_confirm :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result) {
	if !m.monitor_open {
		m.ask.open = false
	}
	if !m.ask.open {
		return
	}
	title, body, confirm: msg.Msg
	switch m.ask.kind {
	case .Unwatch:
		title, body, confirm = .Stop_Watching_Title, .Stop_Watching_Body, .Stop_Watching_Confirm
	case .Remove_Hook:
		title, body, confirm = .Remove_Webhook_Title, .Remove_Webhook_Body, .Remove_Webhook_Confirm
	}
	answer := primer.confirmation_dialog(
		gtx,
		&m.ask.open,
		tr(title),
		trf(gtx, body, safe(gtx, m.ask.target)),
		cancel_content = tr(.Cancel),
		confirm_content = tr(confirm),
		confirm_type = .Danger,
	)
	if answer != .Confirm {
		return
	}
	switch m.ask.kind {
	case .Unwatch:
		send_monitor(gtx, m, r, command.Unwatch{path = command.text_make(m.ask.target)})
	case .Remove_Hook:
		send_monitor(
			gtx,
			m,
			r,
			command.Remove_Webhook{url = command.text_make(m.ask.target)},
			.Webhooks,
		)
	}
}

// focus_within reports whether the keyboard is inside the focus scope id.
// focus_line is the focused area's ancestor scopes after the last route.
@(private)
focus_within :: proc(gtx: ^ui.Ctx, id: ops.Area_Id) -> bool {
	r := gtx.router
	if r == nil {
		return false
	}
	for scope in r.focus_line {
		if scope == id {
			return true
		}
	}
	return false
}

// monitor_info is an info icon beside the label topic, its tooltip the prose
// that explains it, so the dialog shows state and leaves the reading to a hover.
// The icon is named About topic, which no other widget's tag is.
@(private)
monitor_info :: proc(gtx: ^ui.Ctx, topic: msg.Msg, text: string) {
	primer.icon_button(
		gtx,
		.Info,
		trf(gtx, .About, tr(topic)),
		.Invisible,
		size = .Small,
		description = text,
		tooltip_direction = .E,
	)
}

// monitor_label is a switch's or section's label with its info icon after it.
@(private)
monitor_label :: proc(gtx: ^ui.Ctx, label: msg.Msg, explain: string) {
	if ui.row(gtx, gap = 4, align = .Center) {
		primer.text(gtx, tr(label), weight = .Semibold)
		monitor_info(gtx, label, explain)
	}
}

// monitor_body is the Monitoring dialog's column.
@(private)
monitor_body :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result) {
	locked := !unlocked(gtx, m)
	waiting := m.monitor_sent != nil
	ui.column(gtx, gap = 12, align = .Fill)
	if locked {
		// Buy is the way out of a locked dialog, and opens the shop as Licence's does.
		if ui.row(gtx, gap = 12, align = .Center) {
			ui.flexible(gtx, 1)
			primer.inline_message(gtx, tr(.Monitoring_Locked), .Warning)
			if primer.button(gtx, tr(.Buy_Licence), size = .Small) {
				ui.open_url(gtx, m.buy_url if m.buy_url != "" else BUY_URL)
			}
		}
	}
	// The dialog is drawn from the host's first answer, so what that answer
	// settles, the licence warning, the note of how scans will run here and
	// whether the recorder is offered, is there from the dialog's first
	// frame. Everything that changes after, with the switch or an answer,
	// sits in a slot that holds its height either way, so the places
	// below never move.
	// A locked dialog with scans off already carries a warning, and a note of
	// how scans would run is no use while they cannot be turned on.
	if r.note != "" && !(locked && !r.on) {
		primer.inline_message(gtx, r.note, .Warning)
	}
	if ui.row(gtx, gap = 12, align = .Center) {
		ui.flexible(gtx, 1)
		if ui.column(gtx, gap = 2) {
			explain := trf(gtx, .Monitoring_Explain, version.PRODUCT)
			if r.scheduler != "" {
				run := msg.Msg.Monitoring_Scheduler if r.on else msg.Msg.Monitoring_Scheduler_Off
				explain = fmt.aprintf(
					"%s %s",
					explain,
					trf(gtx, run, r.scheduler),
					allocator = gtx.allocator,
				)
			}
			monitor_label(gtx, .Scheduled_Scans, explain)
			// How often scans run, said in both states so the line is as tall off as on.
			// How each place is paced is its own choice below; what the system's
			// scheduler is called is in the info tooltip.
			if primer.slot(gtx, lines = 1, size = .Small) {
				if r.scheduler != "" {
					through :=
						msg.Msg.Monitoring_Through if r.on else msg.Msg.Monitoring_Through_Off
					primer.text(
						gtx,
						trf(gtx, through, version.PRODUCT),
						.Small,
						color = primer.color(.Fg_Color_Muted),
					)
				}
			}
		}
		// The switch shows what it was set to until the host answers, and
		// takes no flip meanwhile: otherwise it would fall back to the
		// host's value the frame after a click and leap again at the
		// answer, with the scheduler being written between.
		on := m.monitor_want.? or_else r.on
		if primer.toggle_switch(
			   gtx,
			   &on,
			   name = tr(.Scheduled_Scans),
			   size = .Small,
			   label_on = "",
			   label_off = "",
			   state = .Disabled if locked && !r.on else .Live,
		   ) &&
		   !waiting {
			m.monitor_want = on
			send_monitor(gtx, m, r, command.Monitoring{on = on})
		}
	}
	// A place with a frequency does nothing while the master switch is off: say so,
	// with the way to turn it on, rather than leave "Every day" to look like a
	// promise. The slot holds the warning's height while places are watched, on or
	// off, so the places below do not move with the switch.
	if !locked && len(r.watched) > 0 {
		if ui.sized(gtx, {min = {0, tok.CONTROL_SMALL_SIZE}}) {
			if !(m.monitor_want.? or_else r.on) {
				if ui.row(gtx, gap = 12, align = .Center) {
					ui.flexible(gtx, 1)
					primer.inline_message(gtx, tr(.Scans_Off_Places), .Warning, .Small)
					state := primer.Interaction.Disabled if waiting else .Live
					if primer.button(gtx, tr(.Turn_On), size = .Small, state = state) && !waiting {
						m.monitor_want = true
						send_monitor(gtx, m, r, command.Monitoring{on = true})
					}
				}
			}
		}
	}
	if r.recorder_shown {
		recorder_row(gtx, m, r, waiting)
	}
	if ui.column(gtx, gap = 8, align = .Fill) {
		primer.heading(gtx, tr(.Watched_Places), level = 2, variant = .Small)
		if len(r.watched) == 0 {
			primer.text(gtx, tr(.Watched_None), color = primer.color(.Fg_Color_Muted))
		}
		for w, i in r.watched {
			watched_row(gtx, m, r, w, i, locked)
			if m.limits_open && m.limits_place == w.place {
				limits_editor(gtx, m, r, w, locked)
			}
		}
		watch_field(gtx, m, r, locked)
	}
	recent_alerts(gtx, r)
	webhooks(gtx, m, r, locked)
}

/*
recorder_row is the recorder's switch, what turning it on installs and that it
asks for administrator rights behind its info icon. Like Scheduled scans, it holds
what it was set to until the host answers; a recorder installed but not running
is warned of in the line under the switches.
*/
@(private)
recorder_row :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, waiting: bool) {
	ui.column(gtx, gap = 2, align = .Fill)
	defer recorder_stopped(gtx, m, r)

	if ui.row(gtx, gap = 12, align = .Center) {
		ui.flexible(gtx, 1)
		monitor_label(gtx, .Record_Changes, trf(gtx, .Record_Changes_Explain, version.PRODUCT))
		on := m.recorder_want.? or_else r.recorder_on
		if primer.toggle_switch(
			   gtx,
			   &on,
			   name = tr(.Record_Changes),
			   size = .Small,
			   label_on = "",
			   label_off = "",
		   ) &&
		   !waiting {
			m.recorder_want = on
			send_monitor(gtx, m, r, command.Recording{on = on})
		}
	}
}

// recorder_stopped is the warning that the recorder is installed but not
// running, in a line under its switch that is there, empty, while the recorder
// is offered, as Scheduled scans' line of where scans run is: the places below
// stay where they are whether it is said or not.
@(private)
recorder_stopped :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result) {
	stopped := r.recorder_on && !r.recorder_running && m.recorder_want == nil
	if primer.slot(gtx, lines = 1, size = .Small) {
		if stopped {
			primer.inline_message(gtx, tr(.Record_Changes_Stopped), .Warning, .Small)
		}
	}
}

// watched_row is one place watched: its path over how its last scan went, how
// often it is scanned, its alerts, and a button to stop watching it.
@(private)
watched_row :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	w: query.Watched_Place,
	i: int,
	locked: bool,
) {
	s := ui.scope_open(gtx, u64(i + 1))
	defer ui.scope_close(&s)
	if ui.row(gtx, gap = 8, align = .Center) {
		ui.flexible(gtx, 1)
		if ui.column(gtx, gap = 0, align = .Fill) {
			place := safe(gtx, w.place)
			primer.truncate(gtx, place, title = place, max_width = ui.INF, weight = .Semibold)
			primer.text(
				gtx,
				last_run_text(gtx, w),
				.Small,
				color = primer.color(.Fg_Color_Danger if run_failed(w) else .Fg_Color_Muted),
			)
		}
		if w.alerting {
			primer.label(gtx, tr(.Alerting), .Danger)
		}
		options := make([]primer.Select_Option, len(query.Frequency), gtx.allocator)
		for e in query.Frequency {
			options[int(e)] = {
				label = tr(EVERY_WORDS[e]),
			}
		}
		at := int(w.every)
		if primer.select(
			gtx,
			options,
			&at,
			size = .Small,
			width = 120,
			name = trf(gtx, .Schedule_Of, safe(gtx, w.place)),
			state = .Disabled if locked else .Live,
		) &&
		   !locked {
			c := watch_of(w)
			c.every = u8(at)
			send_monitor(gtx, m, r, c)
		}
		if primer.icon_button(
			gtx,
			.Bell,
			trf(gtx, .Limits_Of, safe(gtx, w.place)),
			.Invisible,
			size = .Small,
			state = .Disabled if locked else .Live,
		) &&
		   !locked {
			limits_show(m, w)
		}
		if primer.icon_button(
			gtx,
			.Trash,
			trf(gtx, .Stop_Watching, safe(gtx, w.place)),
			.Invisible,
			size = .Small,
		) {
			monitor_ask(m, .Unwatch, w.place)
		}
	}
}

// run_failed is whether w's last scan failed: said in the danger colour, since
// the place is not being watched while it does.
@(private)
run_failed :: proc(w: query.Watched_Place) -> bool {
	return w.scanned && w.problem != ""
}

// last_run_text says how a place's last scan went.
@(private)
last_run_text :: proc(gtx: ^ui.Ctx, w: query.Watched_Place) -> string {
	switch {
	case !w.scanned:
		return tr(.Not_Scanned_Yet)
	case w.problem != "":
		return trf(gtx, .Last_Scan_Failed, taken_text(w.started, gtx.allocator), w.problem)
	}
	return trf(
		gtx,
		.Last_Scanned,
		taken_text(w.started, gtx.allocator),
		human.bytes(w.bytes),
		fmt.aprintf("%.1f", w.seconds, allocator = gtx.allocator),
	)
}

// watch_field is the field that names another place to watch, daily. Its
// trailing folder button opens the platform's folder dialog where the field
// points, and the folder chosen fills the field for Watch to add; a cancel, or
// a platform with no dialog to show, leaves the field to be typed in.
@(private)
watch_field :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, locked: bool) {
	for e in ui.events(gtx, WATCH_PICK) {
		if e.kind == .Picked && e.text != "" && !locked {
			ui.text_set(&m.watch_text, e.text)
		}
	}
	ui.row(gtx, gap = 8, align = .Center)
	ui.flexible(gtx, 1)
	typed := ui.text_string(&m.watch_text)
	edit := primer.text_input(
		gtx,
		&m.watch_text,
		placeholder = tr(.Watch_Placeholder),
		action = .File_Directory,
		action_name = tr(.Watch_Choose),
		block = true,
		name = tr(.Watch_Place),
		state = .Disabled if locked else .Live,
	)
	if edit.action && !locked {
		ui.pick_folder(gtx, WATCH_PICK, typed)
	}
	add := primer.button(
		gtx,
		tr(.Watch),
		leading = .Plus,
		state = .Disabled if locked || typed == "" else .Live,
	)
	if (add || edit.submitted) && !locked && typed != "" && len(typed) <= command.MAX_PATH {
		send_monitor(
			gtx,
			m,
			r,
			command.Watch{path = command.text_make(typed), every = u8(query.Frequency.Daily)},
		)
	}
}

// WATCH_PICK is the area the folder dialog for watch_field answers.
@(private)
WATCH_PICK :: ops.Area_Id(0x6c65_6974_6177_6174) // "leitawat"

// Monitor_Part is the part of the dialog a change was asked from: the webhooks
// show a refusal of their own beneath them, the rest at the top.
Monitor_Part :: enum u8 {
	Dialog,
	Webhooks,
}

// send_monitor sends a change to monitoring, asked from part, and waits for the
// host to say how it went.
@(private)
send_monitor :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	c: command.Command,
	part := Monitor_Part.Dialog,
) {
	m.monitor_sent = r.changed
	m.monitor_part = part
	ui.command(gtx, c)
}

// watch_of is the Watch that leaves w as it is, for a change to one part.
@(private)
watch_of :: proc(w: query.Watched_Place) -> command.Watch {
	return {
		path = command.text_make(w.place),
		every = u8(w.every),
		warn_used = w.warn_used,
		fail_used = w.fail_used,
		min_free = w.min_free,
		full_within = w.full_within,
		growth = w.growth,
	}
}

// limits_show opens the alerts editor under w, or closes it when it is open
// there, its fields holding what w is checked against.
@(private)
limits_show :: proc(m: ^Model, w: query.Watched_Place) {
	if m.limits_open && m.limits_place == w.place {
		m.limits_open = false
		return
	}
	m.limits_open = true
	m.limits_bad = .None
	delete(m.limits_place)
	m.limits_place = strings.clone(w.place)
	number :: proc(n: int) -> string {
		return fmt.tprint(n) if n > 0 else ""
	}
	ui.text_set(&m.limit_warn, number(w.warn_used))
	ui.text_set(&m.limit_fail, number(w.fail_used))
	ui.text_set(&m.limit_free, human.bytes(w.min_free) if w.min_free > 0 else "")
	ui.text_set(&m.limit_days, number(w.full_within))
	m.limit_growth = w.growth
}

// LIMIT_FIELD is how wide an alert's field is drawn.
@(private)
LIMIT_FIELD :: f32(120)

// limits_editor is what w's scans are checked against, as fields to change:
// each empty for none, saved together.
@(private)
limits_editor :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	w: query.Watched_Place,
	locked: bool,
) {
	ui.inset(gtx, {left = 16})
	ui.column(gtx, gap = 6, align = .Fill)
	// The caption is for all the fields, so it heads them, not the checkbox.
	monitor_label(gtx, .Limits, tr(.Limits_Caption))
	// field is a field of the editor and its id, so a bad one can take the keyboard.
	field :: proc(
		gtx: ^ui.Ctx,
		s: ^ui.Text_State,
		label: string,
		bad: bool,
		unit := "",
		example := "",
	) -> ops.Area_Id {
		id: ops.Area_Id
		if ui.row(gtx, gap = 12, align = .Center) {
			ui.flexible(gtx, 1)
			primer.text(gtx, label, .Small)
			primer.text_input(
				gtx,
				s,
				placeholder = example,
				size = .Small,
				trailing_text = unit,
				width = LIMIT_FIELD,
				name = label,
				validation = .Error if bad else .None,
			)
			id = ui.last_widget(gtx).id
		}
		return id
	}
	bad := m.limits_bad
	ids: [Limit_Field]ops.Area_Id
	ids[.Warn] = field(gtx, &m.limit_warn, tr(.Warn_Used_Label), bad == .Warn, "%")
	ids[.Fail] = field(gtx, &m.limit_fail, tr(.Fail_Used_Label), bad == .Fail, "%")
	ids[.Free] = field(gtx, &m.limit_free, tr(.Min_Free_Label), bad == .Free, example = "20 GB")
	ids[.Days] = field(gtx, &m.limit_days, tr(.Full_Within_Label), bad == .Days, tr(.Limits_Days_Unit))
	if bad != .None {
		rule := msg.Msg.Limits_Percent_Invalid
		#partial switch bad {
		case .Free:
			rule = .Limits_Size_Invalid
		case .Days:
			rule = .Limits_Days_Invalid
		}
		primer.inline_message(gtx, tr(rule), .Critical, .Small)
	}
	if ui.row(gtx, gap = 8, align = .Center) {
		ui.flexible(gtx, 1)
		primer.checkbox(gtx, &m.limit_growth, tr(.Growth_Label))
		if primer.button(gtx, tr(.Cancel), size = .Small) {
			m.limits_open = false
		}
		if primer.button(
			   gtx,
			   tr(.Save),
			   .Primary,
			   size = .Small,
			   state = .Disabled if locked else .Live,
		   ) &&
		   !locked {
			c, failed := limits_read(m, w)
			m.limits_bad = failed
			if failed == .None {
				m.limits_open = false
				send_monitor(gtx, m, r, c)
				m.limits_saving = true
			} else {
				ui.focus_request(gtx, ids[failed])
			}
		}
	}
}

/*
limits_read is the Watch the editor's fields make of w, and the first field that
does not read, or .None when they all do: a percent is a whole number from 1 to
100, a size one human.parse_bytes reads, days a whole number; each empty for none.
*/
@(private)
limits_read :: proc(m: ^Model, w: query.Watched_Place) -> (c: command.Watch, bad: Limit_Field) {
	c = watch_of(w)
	whole :: proc(s: ^ui.Text_State, most: int) -> (int, bool) {
		text := strings.trim_space(ui.text_string(s))
		if text == "" {
			return 0, true
		}
		n, read := strconv.parse_int(text, 10)
		return n, read && n >= 1 && n <= most
	}
	ok: bool
	if c.warn_used, ok = whole(&m.limit_warn, 100); !ok {
		return c, .Warn
	}
	if c.fail_used, ok = whole(&m.limit_fail, 100); !ok {
		return c, .Fail
	}
	c.min_free = 0
	if free := strings.trim_space(ui.text_string(&m.limit_free)); free != "" {
		if c.min_free, ok = human.parse_bytes(free); !ok {
			return c, .Free
		}
	}
	if c.full_within, ok = whole(&m.limit_days, 36500); !ok {
		return c, .Days
	}
	c.growth = m.limit_growth
	return c, .None
}

// recent_alerts is the newest alerts the monitor raised, each when and what.
@(private)
recent_alerts :: proc(gtx: ^ui.Ctx, r: ^query.Monitor_Result) {
	ui.column(gtx, gap = 4, align = .Fill)
	primer.heading(gtx, tr(.Recent_Alerts), level = 2, variant = .Small)
	if len(r.alerts) == 0 {
		primer.text(gtx, tr(.Alerts_None), color = primer.color(.Fg_Color_Muted))
		return
	}
	for a, i in r.alerts {
		s := ui.scope_open(gtx, u64(i + 1))
		defer ui.scope_close(&s)
		if ui.row(gtx, gap = 8, align = .Start) {
			primer.text(
				gtx,
				taken_text(a.raised, gtx.allocator),
				.Small,
				color = primer.color(.Fg_Color_Muted),
			)
			ui.flexible(gtx, 1)
			primer.text(gtx, a.text, .Small)
		}
	}
}

/*
webhooks is the person's own servers each new alert goes to: each with whether
it may carry folder paths, a test, its secret to copy, a button to remove it,
and how its last delivery went; then a field to add another. It says what is
sent, where, and how a server checks it, so the person knows what leaves the
machine before they add one.
*/
@(private)
webhooks :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, locked: bool) {
	ui.column(gtx, gap = 8, align = .Fill)
	// What is sent, where and how a server checks it is behind the heading's icon.
	if ui.row(gtx, gap = 4, align = .Center) {
		primer.heading(gtx, tr(.Webhooks), level = 2, variant = .Small)
		monitor_info(gtx, .Webhooks, trf(gtx, .Webhooks_Explain, version.PRODUCT))
	}
	if len(r.webhooks) == 0 {
		primer.text(gtx, tr(.Webhooks_None), color = primer.color(.Fg_Color_Muted))
	}
	for h, i in r.webhooks {
		s := ui.scope_open(gtx, u64(i + 1))
		defer ui.scope_close(&s)
		if ui.column(gtx, gap = 4, align = .Fill) {
			if ui.row(gtx, gap = 8, align = .Center) {
				ui.flexible(gtx, 1)
				if ui.column(gtx, gap = 0, align = .Fill) {
					primer.truncate(
						gtx,
						h.url,
						title = h.url,
						max_width = ui.INF,
						weight = .Semibold,
					)
					if ui.row(gtx, gap = 6, align = .Center) {
						if h.paths {
							primer.label(gtx, tr(.Webhook_Sends_Paths), .Attention)
						}
						ui.flexible(gtx, 1)
						primer.text(
							gtx,
							hook_status(gtx, h),
							.Small,
							color = primer.color(.Fg_Color_Muted),
						)
					}
				}
				if primer.button(
					gtx,
					tr(.Send_Test),
					size = .Small,
					leading = .Paper_Airplane,
					loading = r.testing,
					state = .Disabled if locked || r.testing else .Live,
					name = tr(.Webhook_Testing) if r.testing else trf(gtx, .Send_Test_To, h.url),
				) {
					ui.command(
						gtx,
						command.Command(command.Test_Webhook{url = command.text_make(h.url)}),
					)
				}
				if primer.icon_button(
					gtx,
					.Copy,
					trf(gtx, .Copy_Secret_Of, h.url),
					.Invisible,
					size = .Small,
				) {
					ui.clipboard_write(gtx, h.secret)
					primer.toast_push(&m.toasts, tr(.Secret_Copied), .Success)
				}
				if primer.icon_button(
					gtx,
					.Trash,
					trf(gtx, .Remove_Webhook, h.url),
					.Invisible,
					size = .Small,
				) {
					monitor_ask(m, .Remove_Hook, h.url)
				}
			}
		}
	}
	if ui.row(gtx, gap = 8, align = .Center) {
		ui.flexible(gtx, 1)
		typed := strings.trim_space(ui.text_string(&m.hook_text))
		edit := primer.text_input(
			gtx,
			&m.hook_text,
			placeholder = tr(.Webhook_Url_Placeholder),
			block = true,
			name = tr(.Webhook_Url),
			state = .Disabled if locked else .Live,
		)
		primer.checkbox(gtx, &m.hook_paths, tr(.Webhook_Paths))
		add := primer.button(
			gtx,
			tr(.Add_Webhook),
			leading = .Webhook,
			state = .Disabled if locked || typed == "" else .Live,
		)
		if (add || edit.submitted) && !locked && typed != "" && len(typed) <= command.MAX_PATH {
			send_monitor(
				gtx,
				m,
				r,
				command.Add_Webhook{url = command.text_make(typed), paths = m.hook_paths},
				.Webhooks,
			)
		}
	}
	problem_here(gtx, m, r, .Webhooks)
}

// hook_status says how a webhook's last delivery went, and what waits for it.
@(private)
hook_status :: proc(gtx: ^ui.Ctx, h: query.Hook) -> string {
	said: string
	switch {
	case h.problem != "":
		said = trf(gtx, .Webhook_Failed, h.problem)
	case h.last_sent > 0:
		said = trf(gtx, .Webhook_Last_Sent, taken_text(h.last_sent, gtx.allocator))
	case:
		said = tr(.Webhook_Never)
	}
	if h.waiting > 0 {
		said = strings.concatenate(
			{said, " · ", trf(gtx, .Webhook_Waiting, h.waiting)},
			gtx.allocator,
		)
	}
	return said
}

// problem_here shows why the host refused the last change, under the part of
// the dialog it was asked from.
@(private)
problem_here :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, part: Monitor_Part) {
	if m.monitor_answered && r.problem != "" && m.monitor_part == part {
		primer.inline_message(gtx, r.problem, .Critical)
	}
}
