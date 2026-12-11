package leita_view

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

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
Monitoring, a Pro feature. Monitoring in the settings menu opens a dialog of a
fixed height: it is as tall with no place watched as with six, and with a warning
as without, and only the list of places scrolls. From the top it holds one switch,
Scheduled scans, that hands the monitor to the system's scheduler or takes it
back, over the one line that says how scans run or, in its place, what is wrong,
then the places watched, each with how often it is scanned, how its last scan went and
what it alerts at, and a button for its alerts, which opens a dialog of their own;
a field, under the list, to watch another place, which opens holding the place
scanned now; and a button for the alerts raised and the webhooks they go to, which
opens another. Once the Pro evaluation is over without a licence, the dialog says
so and only lets monitoring be turned off and places removed.

On Linux a second switch at the foot, Record changes as they happen, turns the
recorder of changes on or off (package journal). It is not Pro: it makes every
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

// Limit_Field is a field of the alerts dialog, for which one failed to read.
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
		m.limits_open = false
		m.hooks_open = false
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
	locked := trial_ended(gtx, m)
	if !m.monitor_drawn && ui.text_string(&m.watch_text) == "" && !locked {
		prog, _ := ui.need(gtx, query.Progress{}, query.Progress_Result)
		if prog != nil {
			ui.text_set(&m.watch_text, prog.target)
		}
	}
	close := false
	buttons := [1]primer.Dialog_Button{{content = tr(.Close), clicked = &close}}
	// With no place watched, what the dialog is for is a place to watch: the
	// keyboard starts in the field, which it is asked to for a few frames, the
	// dialog's own start on its first control being kept from it. With places it
	// starts on that control.
	asks_field := len(r.watched) == 0 && !locked
	first := !m.monitor_drawn
	// The dialog is a fixed shell: its height is the same with no place and with
	// six, with a warning and without, and only the list of places scrolls in it.
	// It hangs from the top, not the middle, so that what it holds never moves
	// with the window's height.
	dl := primer.dialog_open(
		gtx,
		&m.monitor_open,
		tr(.Monitoring),
		footer = buttons[:],
		width = .XLarge,
		height = .Small,
		align = .Top,
		narrow = .Fullscreen,
		focus = {prevent = asks_field && first},
	)
	if !dl.visible {
		return
	}
	m.monitor_drawn = true
	if first {
		m.focus_field = FOCUS_FRAMES if asks_field else 0
	}
	if !focus_within(gtx, dl.id) && m.focus_field == 0 {
		ui.focus_first(gtx, dl.id)
	}
	field := monitor_body(gtx, m, r, locked)
	if m.focus_field > 0 {
		if field != 0 && ui.focused(gtx) != field {
			ui.focus_request(gtx, field)
		}
		// The frames count from when the dialog has the keyboard.
		if focus_within(gtx, dl.id) {
			m.focus_field -= 1
		}
	}
	primer.dialog_close(&dl)
	if close {
		m.monitor_open = false
	}
	limits_dialog(gtx, m, r, locked)
	alerts_dialog(gtx, m, r, locked)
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

// FOCUS_FRAMES is how many frames a dialog asks for the keyboard to be taken to
// the control it starts in.
@(private)
FOCUS_FRAMES :: 6

// MONITOR_HEIGHT is the Monitoring dialog's height while it floats, which
// primer.Dialog_Height.Small is; a dialog that covers the window, or one in a
// window too short for it, takes what the window leaves.
MONITOR_HEIGHT :: f32(480)

// MONITOR_WIDTH is the width of a dialog primer.Dialog_Width.XLarge is.
MONITOR_WIDTH :: f32(640)

// dialog_inner_width is how wide the body of a fixed dialog is: the dialog's width less
// the padding of its body.
@(private)
dialog_inner_width :: proc(gtx: ^ui.Ctx) -> f32 {
	if gtx.viewport.x < primer.NARROW_WIDTH {
		return gtx.viewport.x - 32
	}
	return max(min(MONITOR_WIDTH, gtx.viewport.x - 64), primer.DIALOG_MIN_WIDTH) - 32
}

// dialog_room is how tall the body of a fixed dialog is: what the window leaves it
// after its header, its footer and the padding of its body.
@(private)
dialog_room :: proc(gtx: ^ui.Ctx) -> f32 {
	if gtx.viewport.x < primer.NARROW_WIDTH {
		return gtx.viewport.y - RECORD_BODY
	}
	return min(MONITOR_HEIGHT, gtx.viewport.y - primer.DIALOG_VIEWPORT_INSET) - RECORD_BODY
}

// dense_gap is the gap between a fixed dialog's rows: 8, and 4 where the window
// is short, for the rows to fit.
@(private)
dense_gap :: proc(gtx: ^ui.Ctx) -> f32 {
	return 4 if compact(gtx) else 8
}

// line_height is the height of one line of small text, which every status line holds.
@(private)
line_height :: proc() -> f32 {
	return primer.text_style(.Small).line_height
}

// Line_Kind is how a status line reads: said quietly, or as a warning or a failure.
Line_Kind :: enum u8 {
	Muted,
	Warning,
	Critical,
}

// fit_text is s, or when it is wider than room, its first letters and an
// ellipsis, so that it fits: a status line is one line, whatever the language.
@(private)
fit_text :: proc(gtx: ^ui.Ctx, s: string, room: f32, size := primer.Text_Size.Small) -> string {
	if text_width(gtx, s, size) <= room {
		return s
	}
	n := utf8.rune_count_in_string(s)
	lo, hi := 0, n // lo letters fit with the ellipsis, hi do not
	cut :: proc(gtx: ^ui.Ctx, s: string, runes: int) -> string {
		at, seen := len(s), 0
		for _, i in s {
			if seen == runes {
				at = i
				break
			}
			seen += 1
		}
		return strings.concatenate({strings.trim_right_space(s[:at]), "…"}, gtx.allocator)
	}
	for hi - lo > 1 {
		mid := (lo + hi) / 2
		if text_width(gtx, cut(gtx, s, mid), size) <= room {
			lo = mid
		} else {
			hi = mid
		}
	}
	return cut(gtx, s, lo)
}

// status_line is one line of small text in room: quiet, or beside a warning's
// or a failure's icon. A line too long for room is cut, and its whole is a
// tooltip, as detail is when it is given.
@(private)
status_line :: proc(
	gtx: ^ui.Ctx,
	text: string,
	room: f32,
	kind := Line_Kind.Muted,
	detail := "",
) {
	icon := f32(0) if kind == .Muted else 20
	shown := fit_text(gtx, text, room - icon)
	tip := detail if detail != "" else (text if shown != text else "")
	if ui.stack(gtx) {
		switch kind {
		case .Muted:
			primer.text(gtx, shown, .Small, color = primer.color(.Fg_Color_Muted))
		case .Warning:
			primer.inline_message(gtx, shown, .Warning, .Small)
		case .Critical:
			primer.inline_message(gtx, shown, .Critical, .Small)
		}
		if tip != "" {
			primer.tooltip(gtx, tip, ui.last_widget(gtx))
		}
	}
}

// SWITCH_WIDTH is the room a small switch takes.
@(private)
SWITCH_WIDTH :: f32(64)

// monitor_body is the Monitoring dialog's column, and the id of its field to
// watch a place, for the keyboard to start in.
@(private)
monitor_body :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, locked: bool) -> (field: ops.Area_Id) {
	waiting := m.monitor_sent != nil
	gap := dense_gap(gtx)
	width := dialog_inner_width(gtx)
	// Everything but the list has a height that does not depend on the answer, so
	// the list takes what is left and the dialog is as tall with one place as with
	// none, with a warning as without, locked or not.
	status := line_height()
	above := tok.CONTROL_SMALL_SIZE + 2 + status
	below := add_height(gtx)
	blocks := f32(3)
	if r.recorder_shown {
		below += tok.CONTROL_SMALL_SIZE
		blocks += 1
	}
	room := max(dialog_room(gtx) - above - tok.CONTROL_SMALL_SIZE - below - blocks * gap, LIST_FLOOR)
	ui.column(gtx, gap = gap, align = .Fill)
	monitor_scans(gtx, m, r, locked, waiting, width, status)
	// The heading says how many places are watched; the button beside it is for the
	// alerts the monitor raised and the servers they are sent to.
	if ui.row(gtx, gap = 8, align = .Center) {
		ui.flexible(gtx, 1)
		primer.heading(
			gtx,
			trf(gtx, .Watched_Count, fmt.tprint(len(r.watched))),
			level = 2,
			variant = .Small,
		)
		if primer.button(gtx, tr(.Alerts_Webhooks), size = .Small) {
			m.hooks_open = true
		}
	}
	// The list is the one part that scrolls: a fixed height, empty or full.
	if ui.sized(gtx, {min = {0, room}, max = {0, room}}) {
		ui.scroll_box(gtx)
		ui.column(gtx, gap = 4, align = .Fill)
		if len(r.watched) == 0 {
			primer.text(gtx, tr(.Watched_None), color = primer.color(.Fg_Color_Muted))
		}
		for w, i in r.watched {
			watched_row(gtx, m, r, w, i, locked, width)
		}
	}
	field = watch_field(gtx, m, r, locked)
	if r.recorder_shown {
		recorder_row(gtx, m, r, waiting, width)
	}
	return
}

// add_height is the height of the field that names a place, and of Watch: a
// small control, as the rest of a short window's, where the window is short.
@(private)
add_height :: proc(gtx: ^ui.Ctx) -> f32 {
	return tok.CONTROL_SMALL_SIZE if compact(gtx) else tok.CONTROL_MEDIUM_SIZE
}

// LIST_FLOOR is the least the list of places is kept to: a place and a half.
@(private)
LIST_FLOOR :: f32(56)

// monitor_scans is Scheduled scans: its switch, and under it the one line that
// says how scans run, or, in the same place and height, what is wrong: a licence
// that has ended, a note of how they run here, places watched with the scans off.
@(private)
monitor_scans :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	locked, waiting: bool,
	width, status: f32,
) {
	ui.column(gtx, gap = 2, align = .Fill)
	on := m.monitor_want.? or_else r.on
	if ui.row(gtx, gap = 12, align = .Center) {
		ui.flexible(gtx, 1)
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
		// Buy is the way out of a locked dialog, and opens the shop as Licence's does.
		if locked && primer.button(gtx, tr(.Buy_Licence), size = .Small) {
			ui.open_url(gtx, m.buy_url if m.buy_url != "" else BUY_URL)
		}
		// The switch shows what it was set to until the host answers, and
		// takes no flip meanwhile: otherwise it would fall back to the
		// host's value the frame after a click and leap again at the
		// answer, with the scheduler being written between.
		flip := on
		if primer.toggle_switch(
			   gtx,
			   &flip,
			   name = tr(.Scheduled_Scans),
			   size = .Small,
			   label_on = "",
			   label_off = "",
			   state = .Disabled if locked && !r.on else .Live,
		   ) &&
		   !waiting {
			m.monitor_want = flip
			send_monitor(gtx, m, r, command.Monitoring{on = flip})
		}
	}
	// One line, held whether it says anything or not.
	if ui.sized(gtx, {min = {0, status}}) {
		switch {
		case locked:
			// The whole of what is locked is the tooltip of the line.
			status_line(gtx, tr(.Monitoring_Locked_Short), width, .Warning, tr(.Monitoring_Locked))
		case r.note != "":
			status_line(gtx, r.note, width, .Warning)
		case len(r.watched) > 0 && !on:
			status_line(gtx, tr(.Scans_Off_Places), width, .Warning)
		case r.scheduler != "":
			through := msg.Msg.Monitoring_Through if r.on else msg.Msg.Monitoring_Through_Off
			status_line(gtx, trf(gtx, through, version.PRODUCT), width)
		}
	}
}

/*
recorder_row is the recorder's switch, what turning it on installs and that it
asks for administrator rights behind its info icon, and a line of whether it
runs. Like Scheduled scans, it holds what it was set to until the host answers;
a recorder installed but not running is warned of in that line.
*/
@(private)
recorder_row :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	waiting: bool,
	width: f32,
) {
	if ui.row(gtx, gap = 12, align = .Center) {
		monitor_label(gtx, .Record_Changes, trf(gtx, .Record_Changes_Explain, version.PRODUCT))
		// The label, the gap monitor_label leaves, and its info button.
		label := text_width(gtx, tr(.Record_Changes), .Medium, .Semibold) + 4 + tok.CONTROL_SMALL_SIZE
		ui.flexible(gtx, 1)
		stopped := r.recorder_on && !r.recorder_running && m.recorder_want == nil
		running := r.recorder_on && r.recorder_running && m.recorder_want == nil
		room := width - label - SWITCH_WIDTH - 24
		if ui.row(gtx, gap = 0, align = .Center) {
			switch {
			case stopped:
				status_line(
					gtx,
					tr(.Record_Changes_Stopped_Short),
					room,
					.Warning,
					tr(.Record_Changes_Stopped),
				)
			case running:
				status_line(gtx, tr(.Record_Changes_Running), room)
			}
		}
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

// watched_row is one place watched: its path over how its last scan went and its
// alerts, how often it is scanned, a button for its alerts, and one to stop
// watching it. Each control names its place.
@(private)
watched_row :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	w: query.Watched_Place,
	i: int,
	locked: bool,
	//review:ignore odin-allocator-parameter the frame's allocator is gtx.allocator, as in every proc of this file
	width: f32,
) {
	s := ui.scope_open(gtx, u64(i + 1))
	defer ui.scope_close(&s)

	alerts_w := text_width(gtx, tr(.Limits), .Small, .Semibold) + 28
	fixed := SCHEDULE_WIDTH + alerts_w + tok.CONTROL_SMALL_SIZE + 3 * 8 + SCROLLBAR
	if w.alerting {
		fixed += text_width(gtx, tr(.Alerting), .Small, .Semibold) + 20 + 8
	}
	room := max(width - fixed, 40)

	if ui.row(gtx, gap = 8, align = .Center) {
		ui.flexible(gtx, 1)
		if ui.column(gtx, gap = 0, align = .Fill) {
			shown := safe(gtx, w.place)
			label := cut_path(gtx, shown, room)
			if ui.stack(gtx) {
				primer.truncate(
					gtx,
					label,
					title = shown if label != shown else "",
					max_width = ui.INF,
					weight = .Semibold,
				)
				if label != shown {
					primer.tooltip(gtx, raw_tip_text(gtx, w.place), ui.last_widget(gtx))
				}
			}
			status_line_of(gtx, place_status(gtx, w), room, .Critical if run_failed(w) else .Muted)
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
			width = SCHEDULE_WIDTH,
			name = trf(gtx, .Schedule_Of, safe(gtx, w.place)),
			state = .Disabled if locked else .Live,
		) &&
		   !locked {
			c := watch_of(w)
			c.every = u8(at)
			send_monitor(gtx, m, r, c)
		}
		if primer.button(
			   gtx,
			   tr(.Limits),
			   size = .Small,
			   name = trf(gtx, .Limits_Of, safe(gtx, w.place)),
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

// SCHEDULE_WIDTH is how wide a place's frequency select is drawn, and SCROLLBAR
// the room kept for the list's scroll bar.
@(private)
SCHEDULE_WIDTH :: f32(112)
@(private)
SCROLLBAR :: f32(16)

// status_line_of is a place's one line of small text, the danger colour for a
// failed scan, cut to room with its whole in a tooltip.
@(private)
status_line_of :: proc(gtx: ^ui.Ctx, text: string, room: f32, kind: Line_Kind) {
	shown := fit_text(gtx, text, room)
	if ui.stack(gtx) {
		ink := primer.color(.Fg_Color_Danger if kind == .Critical else .Fg_Color_Muted)
		primer.text(gtx, shown, .Small, color = ink)
		if shown != text {
			primer.tooltip(gtx, text, ui.last_widget(gtx))
		}
	}
}

// place_status is a place's line: how its last scan went, then the alerts it is
// checked against, when it has any.
@(private)
place_status :: proc(gtx: ^ui.Ctx, w: query.Watched_Place) -> string {
	said := last_run_text(gtx, w)
	if a := place_alerts(gtx, w); a != "" {
		said = strings.concatenate({said, " · ", a}, gtx.allocator)
	}
	return said
}

// place_alerts says what w is alerted at: its percents, as "80% / 95%", or that
// others are set, or nothing.
@(private)
//review:ignore odin-allocator-parameter the frame's allocator is gtx.allocator, as in every proc of this file
place_alerts :: proc(gtx: ^ui.Ctx, w: query.Watched_Place) -> string {
	percents: [2]string
	count := 0
	if w.warn_used > 0 {
		percents[count] = fmt.aprintf("%d%%", w.warn_used, allocator = gtx.allocator)
		count += 1
	}
	if w.fail_used > 0 {
		percents[count] = fmt.aprintf("%d%%", w.fail_used, allocator = gtx.allocator)
		count += 1
	}
	if count > 0 {
		return trf(gtx, .Place_Alerts, strings.join(percents[:count], " / ", gtx.allocator))
	}
	if w.min_free > 0 || w.full_within > 0 || w.growth {
		return tr(.Place_Alerts_Other)
	}
	return ""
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

// watch_field is the field that names another place to watch, daily, and the id of
// the field. Its trailing folder button opens the platform's folder dialog where
// the field points, and the folder chosen fills the field for Watch to add; a
// cancel, or a platform with no dialog to show, leaves the field to be typed in.
// It stands under the list, outside what scrolls.
@(private)
watch_field :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	locked: bool,
) -> (
	id: ops.Area_Id,
) {
	for e in ui.events(gtx, WATCH_PICK) {
		if e.kind == .Picked && e.text != "" && !locked {
			ui.text_set(&m.watch_text, e.text)
		}
	}
	ui.row(gtx, gap = 8, align = .Center)
	ui.flexible(gtx, 1)
	typed := ui.text_string(&m.watch_text)
	small := compact(gtx)
	edit := primer.text_input(
		gtx,
		&m.watch_text,
		placeholder = tr(.Watch_Placeholder),
		size = .Small if small else .Medium,
		action = .File_Directory,
		action_name = tr(.Watch_Choose),
		block = true,
		name = tr(.Watch_Place),
		state = .Disabled if locked else .Live,
	)
	id = ui.last_widget(gtx).id
	if edit.action && !locked {
		ui.pick_folder(gtx, WATCH_PICK, typed)
	}
	add := primer.button(
		gtx,
		tr(.Watch),
		size = .Small if small else .Medium,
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
	return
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

// limits_show opens the alerts dialog for w, its fields holding what w is
// checked against.
@(private)
limits_show :: proc(m: ^Model, w: query.Watched_Place) {
	m.limits_open = true
	m.limits_fresh = FOCUS_FRAMES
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

// limits_dialog is what a place's scans are checked against, as fields to change:
// each empty for none, saved together with Save, which is the dialog's one Primary.
// It opens over Monitoring and Escape or Cancel goes back to it.
@(private)
limits_dialog :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, locked: bool) {
	if !m.limits_open {
		return
	}
	w: query.Watched_Place
	found := false
	for p in r.watched {
		if p.place == m.limits_place {
			w, found = p, true
		}
	}
	if !found {
		m.limits_open = false
		return
	}
	cancel, save := false, false
	buttons := [2]primer.Dialog_Button {
		{content = tr(.Cancel), clicked = &cancel},
		{content = tr(.Save), type = .Primary, disabled = locked, clicked = &save},
	}
	place := cut_path(gtx, safe(gtx, w.place), dialog_inner_width(gtx) - 120, size = .Small)
	dl := primer.dialog_open(
		gtx,
		&m.limits_open,
		tr(.Limits),
		subtitle = place,
		subtitle_inline = true,
		footer = buttons[:],
		width = .Large,
		narrow = .Fullscreen,
	)
	if !dl.visible {
		return
	}
	ids := limits_fields(gtx, m, locked)
	primer.dialog_close(&dl)
	if cancel {
		m.limits_open = false
	}
	if save && !locked {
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
	if m.limits_fresh > 0 {
		if ui.focused(gtx) != ids[.Warn] {
			ui.focus_request(gtx, ids[.Warn])
		}
		if focus_within(gtx, dl.id) {
			m.limits_fresh -= 1
		}
	}
}

// limits_fields is the dialog's fields, and the id of each, so that a bad one can
// take the keyboard.
@(private)
limits_fields :: proc(gtx: ^ui.Ctx, m: ^Model, locked: bool) -> (ids: [Limit_Field]ops.Area_Id) {
	ui.column(gtx, gap = dense_gap(gtx), align = .Fill)
	// field is a field of the dialog and its id, so a bad one can take the keyboard.
	field :: proc(
		gtx: ^ui.Ctx,
		s: ^ui.Text_State,
		label: string,
		bad, locked: bool,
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
				state = .Disabled if locked else .Live,
			)
			id = ui.last_widget(gtx).id
		}
		return id
	}
	bad := m.limits_bad
	ids[.Warn] = field(gtx, &m.limit_warn, tr(.Warn_Used_Label), bad == .Warn, locked, "%")
	ids[.Fail] = field(gtx, &m.limit_fail, tr(.Fail_Used_Label), bad == .Fail, locked, "%")
	ids[.Free] = field(gtx, &m.limit_free, tr(.Min_Free_Label), bad == .Free, locked, example = "20 GB")
	ids[.Days] = field(
		gtx,
		&m.limit_days,
		tr(.Full_Within_Label),
		bad == .Days,
		locked,
		tr(.Limits_Days_Unit),
	)
	// What Warn and Alert are, and that an empty box is skipped, is the tooltip of
	// the last row, whose box it is the caption of.
	if ui.row(gtx, gap = 4, align = .Center) {
		primer.checkbox(gtx, &m.limit_growth, tr(.Growth_Label), state = .Disabled if locked else .Live)
		monitor_info(gtx, .Limits, tr(.Limits_Caption))
	}
	// A bad field's rule, in a line that is there, empty, while every field reads.
	if ui.sized(gtx, {min = {0, line_height()}}) {
		if bad != .None {
			rule := msg.Msg.Limits_Percent_Invalid
			#partial switch bad {
			case .Free:
				rule = .Limits_Size_Invalid
			case .Days:
				rule = .Limits_Days_Invalid
			}
			status_line(gtx, tr(rule), dialog_inner_width(gtx), .Critical)
		}
	}
	return
}

/*
limits_read is the Watch the dialog's fields make of w, and the first field that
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

// Alerts_Tab is a part of the dialog of alerts and webhooks, in the order of its
// segments.
Alerts_Tab :: enum u8 {
	Recent,
	Webhooks,
}

// alerts_dialog is the alerts the monitor raised and the webhooks they go to, two
// parts of one dialog that opens over Monitoring, a segment each so that each has
// the dialog's height: the dialog does not change as one is chosen.
@(private)
alerts_dialog :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, locked: bool) {
	if !m.hooks_open {
		return
	}
	close := false
	buttons := [1]primer.Dialog_Button{{content = tr(.Close), clicked = &close}}
	if primer.dialog(
		gtx,
		&m.hooks_open,
		tr(.Alerts_Webhooks),
		footer = buttons[:],
		width = .XLarge,
		height = .Small,
		align = .Top,
		narrow = .Fullscreen,
	) {
		gap := dense_gap(gtx)
		ui.column(gtx, gap = gap, align = .Fill)
		segments := [2]primer.Segment{{label = tr(.Recent_Alerts)}, {label = tr(.Webhooks)}}
		at := int(m.hooks_tab)
		if primer.segmented_control(gtx, segments[:], &at, name = tr(.Alerts_Webhooks)) {
			m.hooks_tab = Alerts_Tab(at)
		}
		head := tok.CONTROL_MEDIUM_SIZE + gap
		switch m.hooks_tab {
		case .Recent:
			recent_alerts(gtx, r, max(dialog_room(gtx) - head, LIST_FLOOR))
		case .Webhooks:
			webhooks(gtx, m, r, locked, dialog_room(gtx) - head)
		}
	}
	if close {
		m.hooks_open = false
	}
}

// recent_alerts is the newest alerts the monitor raised, each when and what, in a
// list of room's height.
@(private)
recent_alerts :: proc(gtx: ^ui.Ctx, r: ^query.Monitor_Result, room: f32) {
	if ui.sized(gtx, {min = {0, room}, max = {0, room}}) {
		ui.scroll_box(gtx)
		ui.column(gtx, gap = 4, align = .Fill)
		if len(r.alerts) == 0 {
			primer.text(gtx, tr(.Alerts_None), color = primer.color(.Fg_Color_Muted))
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
}

/*
webhooks is the person's own servers each new alert goes to: a list of them,
each with whether it may carry folder paths, a test, its secret to copy, a button
to remove it, and how its last delivery went; then, under the list and outside
what scrolls, a field to add another. What is sent and where is behind the
heading's icon, and how a server checks a request is behind the copy button.
*/
@(private)
webhooks :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Monitor_Result, locked: bool, total: f32) {
	gap := dense_gap(gtx)
	// Under the list: the field and its button, the checkbox, and the line of a refusal.
	below := tok.CONTROL_MEDIUM_SIZE + CHECKBOX_HEIGHT + line_height() + 3 * gap
	room := max(total - below, LIST_FLOOR)
	if ui.sized(gtx, {min = {0, room}, max = {0, room}}) {
		ui.scroll_box(gtx)
		ui.column(gtx, gap = 8, align = .Fill)
		// What is sent, where and how a server checks it is behind this icon.
		if ui.row(gtx, gap = 4, align = .Center) {
			primer.text(gtx, tr(.Webhooks_Sends), .Small, color = primer.color(.Fg_Color_Muted))
			monitor_info(gtx, .Webhooks, trf(gtx, .Webhooks_Explain, version.PRODUCT))
		}
		if len(r.webhooks) == 0 {
			primer.text(gtx, tr(.Webhooks_None), color = primer.color(.Fg_Color_Muted))
		}
		for h, i in r.webhooks {
			hook_row(gtx, m, r, h, i, locked)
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
	primer.checkbox(
		gtx,
		&m.hook_paths,
		tr(.Webhook_Paths),
		state = .Disabled if locked else .Live,
	)
	if ui.sized(gtx, {min = {0, line_height()}}) {
		if m.monitor_answered && r.problem != "" && m.monitor_part == .Webhooks {
			status_line(gtx, r.problem, dialog_inner_width(gtx), .Critical)
		}
	}
}

// CHECKBOX_HEIGHT is the height of a checkbox and its label.
@(private)
CHECKBOX_HEIGHT :: f32(20)

// hook_row is one webhook: its url over its last delivery, and its buttons.
@(private)
hook_row :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	r: ^query.Monitor_Result,
	h: query.Hook,
	i: int,
	locked: bool,
) {
	s := ui.scope_open(gtx, u64(i + 1))
	defer ui.scope_close(&s)

	if ui.row(gtx, gap = 8, align = .Center) {
		ui.flexible(gtx, 1)
		if ui.column(gtx, gap = 0, align = .Fill) {
			primer.truncate(gtx, h.url, title = h.url, max_width = ui.INF, weight = .Semibold)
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
			ui.command(gtx, command.Command(command.Test_Webhook{url = command.text_make(h.url)}))
		}
		if primer.icon_button(
			gtx,
			.Copy,
			trf(gtx, .Copy_Secret_Of, h.url),
			.Invisible,
			size = .Small,
			description = tr(.Webhooks_Signing),
			tooltip_direction = .W,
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
