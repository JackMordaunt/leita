package leita_view

import "core:fmt"
import "core:time"

import "jm:timefmt"
import "jm:ui"
import "jm:ui/ops"
import "jm:ui/primer"

import "../../human"
import "../command"
import "../query"

/*
Activity: Activity in the settings menu opens a dialog that lists what leita
changed on disk at the person's request, newest first, as `leita history` does,
under a heading for each day, Today and Yesterday by name: when, in the local
time zone, what, how much, and why it failed when it did. A row's Copy path puts
its path on the clipboard, for a message to whoever asks what happened to a
folder; it shows while the pointer is over the row or the keyboard is on it.

The record is the host's to read, from the store the scans are kept in; the
dialog asks for it only while it is open, so a deletion made with it open
appears at once.
*/

// RECORD_HEIGHT is how tall the list is at most, which is eight rows; the rest
// scroll.
RECORD_HEIGHT :: f32(8 * 48)

// RECORD_FLOOR is the least the list is kept to in a short window: three rows.
RECORD_FLOOR :: f32(3 * 48)

// RECORD_ROW is the height of a row: the path over what came of it.
RECORD_ROW :: f32(48)

// RECORD_HEAD is the height of a day's heading, which is shorter than a row: its
// text stands at the foot of it, by the rows it names.
RECORD_HEAD :: f32(32)

// RECORD_TIME is the room a row's time has: HH:MM in small type.
RECORD_TIME :: f32(40)

// RECORD_ICON is the side of the icons a row carries: what was done, which is a
// failure's red cross when it failed.
RECORD_ICON :: f32(16)

// RECORD_GAP is the space between a row's parts.
RECORD_GAP :: f32(12)

// RECORD_ROOM is the width a path has under the unavailable record's warning: an
// XLarge dialog's 640px, less the padding of its body.
RECORD_ROOM :: f32(640 - 2 * 16)

// RECORD_COPY is the room Copy path takes: a medium icon button.
RECORD_COPY :: f32(32)

// RECORD_CHROME is what the dialog takes of the window besides its list: 64px
// above it, the header, the footer and the padding of the body, and the 48px
// the dialog leaves clear below.
RECORD_CHROME :: f32(64 + 150 + 48)

// RECORD_DAY is how long a day is, for the number of a day.
RECORD_DAY :: i64(86_400)

// Record_Entry is a line of the list: a day's heading, or the action at index.
Record_Entry :: struct {
	header: bool,
	index:  int, // the action, for a row
	day:    i64, // the local day, for a heading, as record_day numbers it
}

@(private)
Record_List :: struct {
	r:       ^query.Record_Result,
	entries: []Record_Entry,
	now:     i64, // the clock the headings say Today by
}

// record_dialog is Activity, over everything while it is open.
@(private)
record_dialog :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if !m.record_open {
		return
	}
	r, _ := ui.need(gtx, query.Record{}, query.Record_Result)
	close := false
	buttons := [1]primer.Dialog_Button{{content = tr(.Close), clicked = &close}}
	if primer.dialog(
		gtx,
		&m.record_open,
		tr(.Activity),
		footer = buttons[:],
		width = .XLarge,
		align = .Top,
	) {
		// One child at a time, so no column: one around the list takes all the
		// height the dialog may have, and the rows sit at its foot.
		switch {
		case r == nil:
			primer.text(gtx, tr(.Looking), color = primer.color(.Fg_Color_Muted))
		case !r.kept:
			record_unavailable(gtx, r)
		case len(r.actions) == 0:
			primer.text(gtx, tr(.Activity_Empty), color = primer.color(.Fg_Color_Muted))
		case:
			record_list(gtx, m, r)
		}
	}
	if close {
		m.record_open = false
	}
}

// record_unavailable is why there is no record and what can be done: the store
// that could not be opened, the system's reason, and a Try again, which asks the
// host to open it afresh.
@(private)
record_unavailable :: proc(gtx: ^ui.Ctx, r: ^query.Record_Result) {
	ui.column(gtx, gap = 8, align = .Fill)
	primer.inline_message(gtx, tr(.Activity_Unavailable), .Warning)
	muted := primer.color(.Fg_Color_Muted)
	if r.store != "" {
		primer.text(
			gtx,
			cut_path(gtx, safe(gtx, r.store), RECORD_ROOM, size = .Small),
			.Small,
			color = muted,
		)
	}
	if r.why != "" {
		primer.text(gtx, safe(gtx, r.why), .Small, color = muted)
	}
	if ui.row(gtx, gap = 8, align = .Center) {
		if primer.button(gtx, tr(.Try_Again), leading = .Sync) {
			ui.command(gtx, command.Command(command.Reopen_History{}))
		}
	}
}

// record_day is the number of the local day that unix falls in: whole days since
// 1970-01-01 as the time zone then kept them, so that two instants share it
// exactly when they share a date on the wall.
record_day :: proc(unix: i64) -> i64 {
	local := unix + i64(timefmt.local_parts(time.unix(unix, 0)).offset)
	day := local / RECORD_DAY
	if local % RECORD_DAY < 0 {
		day -= 1
	}
	return day
}

// record_day_text names the day numbered day, as the clock now stands: Today,
// Yesterday, or the date, day month year, in the order of the language in use.
record_day_text :: proc(day, now: i64, allocator := context.temp_allocator) -> string {
	switch record_day(now) - day {
	case 0:
		return tr(.Record_Today)
	case 1:
		return tr(.Record_Yesterday)
	}
	y, mon, d := time.date(time.unix(day * RECORD_DAY, 0))
	return date_text(d, mon, fmt.tprint(y), .Date_Year, allocator)
}

// record_entries lays the actions out as lines, a heading ahead of the first of
// each day: the record is newest first, so a day's actions are together.
record_entries :: proc(entries: ^[dynamic]Record_Entry, actions: []query.Action) {
	clear(entries)
	last: i64
	for a, i in actions {
		day := record_day(a.taken)
		if i == 0 || day != last {
			append(entries, Record_Entry{header = true, day = day})
			last = day
		}
		append(entries, Record_Entry{index = i})
	}
}

// record_line is how tall line i of the list is: a heading, or a row.
@(private)
record_line :: proc(e: Record_Entry) -> f32 {
	return RECORD_HEAD if e.header else RECORD_ROW
}

// record_list is the lines, set in a list of RECORD_HEIGHT or less, and of less
// where the window is too short for the dialog to keep clear of its edge; only
// those in view are laid out: the record keeps a thousand. It is a list of lines
// of two heights, so it is not ui.list, which measures one and assumes the rest.
@(private)
record_list :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Record_Result) {
	// The lines are worked out again when the record changes, not every frame:
	// each takes a look up of the time zone.
	key := [3]i64{i64(len(r.actions)), r.actions[0].taken, r.actions[len(r.actions) - 1].taken}
	if key != m.record_key || len(m.record_entries) == 0 {
		record_entries(&m.record_entries, r.actions)
		m.record_key = key
	}

	entries := m.record_entries[:]
	content := f32(0)
	for e in entries {
		content += record_line(e)
	}

	room := max(gtx.viewport.y - RECORD_CHROME, RECORD_FLOOR)
	view := min(content, RECORD_HEIGHT, room)
	cs := gtx.constraints
	width := cs.max.x if ui.is_finite(cs.max.x) else 600

	now := m.record_now
	if now == 0 {
		now = time.to_unix_seconds(time.now())
	}
	list := Record_List{r, entries, now}

	s := &m.record_list
	size := ui.constrain(cs, {width, view})
	if ui.sized(gtx, {min = {width, view}, max = {width, view}}) {
		if ui.clip_box(gtx) {
			if ui.stack(gtx) {
				// The wheel and the scroll bar come first, so that a drag moves
				// the lines this frame; the bar is painted after them.
				p := ui.widget_open(gtx, 0)
				for ev in ui.events(gtx, p.id) {
					if ev.kind == .Scroll {
						s.offset += ev.scroll.y * ui.SCROLL_STEP
					}
				}
				s.offset = clamp(s.offset, 0, max(content - view, 0))
				s.offset = ui.scroll_bar_handle(gtx, ui.id_mix(p.id, 1), .Vertical, size, content, s.offset)
				ops.input_area(gtx.scene, p.id, ops.Rect{0, 0, size.x, size.y}, {.Scroll})
				ui.widget_close(gtx, &p, {size = {0, 0}})

				saved := gtx.layout.scope

				top := f32(0)
				for e, i in entries {
					h := record_line(e)
					if top + h > s.offset && top < s.offset + size.y {
						ops.transform_push(gtx.scene, ops.translate(0, top - s.offset))
						gtx.layout.scope = ui.id_mix(p.id, u64(i))
						record_row(gtx, i, &list)
						ops.transform_pop(gtx.scene)
					}
					top += h
				}
				gtx.layout.scope = saved

				q := ui.widget_open(gtx, 0)
				ui.scroll_bar_paint(gtx, ui.id_mix(p.id, 1), .Vertical, size, content, s.offset)
				ui.widget_close(gtx, &q, {size = {0, 0}})
			}
		}
	}
}

// RECORD_HOVER mixes a row's id into that of its observer of the pointer.
@(private)
RECORD_HOVER :: u64(0x7265636f7264)

// Record_Hover is whether the pointer is over a row, and whether the keyboard is
// on its Copy path: what shows it.
@(private)
Record_Hover :: struct {
	over, focus: bool,
}

// record_row draws line i of the record: a day's heading, or an action's time,
// the icon of what was done, its path cut to the room the rest leave, and under
// the path how it went, then whether it failed, how much it freed and Copy path.
@(private)
record_row :: proc(gtx: ^ui.Ctx, i: int, user: rawptr) {
	l := (^Record_List)(user)
	e := l.entries[i]
	cs := gtx.constraints
	width := cs.max.x - PAD if ui.is_finite(cs.max.x) else 600
	line := record_line(e)
	ui.sized(gtx, {min = {cs.min.x, line}, max = {cs.max.x, line}})
	// Clear of the list's scroll bar.
	ui.inset(gtx, {right = PAD})

	if e.header {
		record_heading(gtx, record_day_text(e.day, l.now, gtx.allocator))
		return
	}

	a := l.r.actions[e.index]
	muted := primer.color(.Fg_Color_Muted)
	p := ui.widget_open(gtx, 0)
	hover := ui.widget_data(gtx, p.id, Record_Hover)
	watch := ui.id_mix(p.id, RECORD_HOVER)
	for ev in ui.events(gtx, watch) {
		#partial switch ev.kind {
		case .Enter:
			hover.over = true
		case .Leave:
			hover.over = false
		}
	}

	ops.observer_area(gtx.scene, watch, ops.Rect{0, 0, width, RECORD_ROW})

	// A failure freed nothing, so its size is a dash, not a number.
	size := human.bytes(a.bytes) if !a.failed else "—"
	room := width - RECORD_TIME - RECORD_ICON - SIZE_WIDTH - RECORD_COPY - 4 * RECORD_GAP
	clicked := false
	if ui.row(gtx, gap = RECORD_GAP, align = .Center) {
		if ui.sized(gtx, {min = {RECORD_TIME, 0}, max = {RECORD_TIME, ui.INF}}) {
			primer.text(gtx, record_time(a.taken), .Small, color = muted)
		}
		if a.failed {
			record_icon(
				gtx,
				.X_Circle_Fill,
				primer.color(.Fg_Color_Danger),
				said = tr(.Failed),
				description = record_how(gtx, a),
			)
		} else {
			record_icon(gtx, record_kind_icon(a.kind), muted)
		}
		ui.flexible(gtx, 1)
		if ui.column(gtx, gap = 2) {
			shown := safe(gtx, a.path)
			label := cut_path(gtx, shown, room)
			if ui.stack(gtx) {
				primer.truncate(
					gtx,
					label,
					title = safe(gtx, a.path) if label != shown else "",
					max_width = room,
				)
				if label != shown {
					primer.tooltip(gtx, raw_tip_text(gtx, a.path), ui.last_widget(gtx))
				}
			}
			if how := record_how(gtx, a); how != "" {
				ink := primer.color(.Fg_Color_Danger if a.failed else .Fg_Color_Muted)
				cut := text_width(gtx, how, .Small) > room
				if ui.stack(gtx) {
					primer.truncate(
						gtx,
						how,
						title = how if cut else "",
						max_width = room,
						size = .Small,
						color = ink,
					)
					if cut {
						primer.tooltip(
							gtx,
							raw_tip_text(gtx, record_how(gtx, a, raw = true)),
							ui.last_widget(gtx),
						)
					}
				}
			}
		}
		size_cell(gtx, size, color = muted)
		// Copy path is there to be found, and out of sight until it is wanted:
		// a row of thirty of them is noise. It is laid out and Tab reaches it
		// all the same, which is when it shows.
		clicked, hover.focus = record_copy(gtx, a.path, !(hover.over || hover.focus))
	}
	ui.widget_close(gtx, &p, {size = {width, RECORD_ROW}})
	if clicked {
		ui.clipboard_write(gtx, a.path)
	}
}

// record_copy is Copy path, drawn unless faded: whether it was pressed, and
// whether the keyboard is on it, which is when it is drawn.
@(private)
record_copy :: proc(gtx: ^ui.Ctx, path: string, faded: bool) -> (pressed, focus: bool) {
	pressed = primer.icon_button(
		gtx,
		.Copy,
		tr(.Copy_Path),
		.Invisible,
		description = safe(gtx, path),
		faded = faded,
	)
	button := ui.last_widget(gtx)
	focus = button.id != 0 && button.id == ui.focused(gtx)
	return
}

// record_heading is the line that names a day, over the rows of that day: small
// semibold type, at the foot of its line so that it sits by what it names.
@(private)
record_heading :: proc(gtx: ^ui.Ctx, day: string) {
	if ui.column(gtx, align = .Start) {
		ui.fill_space(gtx)
		primer.heading(gtx, day, 3, .Small, color = primer.color(.Fg_Color_Muted))
		ui.spacer(gtx, 4)
	}
}

// record_icon is a small icon in ink, which says nothing to a reader unless it
// has said: one that stands for a word is named, and described by more.
@(private)
record_icon :: proc(
	gtx: ^ui.Ctx,
	ic: primer.Icon,
	ink: ops.Color,
	said := "",
	description := "",
	loc := #caller_location,
) {
	p := ui.widget_open(gtx, 0, loc)

	primer.icon(gtx, ic, {0, 0}, RECORD_ICON, ink)
	if said != "" {
		ui.semantics(
			gtx,
			&p,
			{
				role = .Image,
				label = ui.frame_string(gtx, said),
				description = ui.frame_string(gtx, description),
			},
		)
	}

	ui.widget_close(gtx, &p, {size = {RECORD_ICON, RECORD_ICON}})
}

// record_kind_icon is the icon of a kind of action, each its own.
@(private)
record_kind_icon :: proc(k: query.Action_Kind) -> primer.Icon {
	switch k {
	case .Trash:
		return .Trash
	case .Delete:
		return .File_Removed
	case .Empty_Trash:
		return .Archive
	case .Rename:
		return .Pencil
	}
	return .None
}

// record_time is when an action was taken, to the minute, in the local time zone;
// the day is the heading's.
@(private)
record_time :: proc(taken: i64, allocator := context.temp_allocator) -> string {
	return timefmt.local(time.unix(taken, 0), "%H:%M", allocator)
}

// record_how says what an action did and how it went: why it failed, or what it
// came to, so that a move to the Trash, which can be put back, is told from a
// deletion, which cannot. "" only for a rename of an old record, which kept no
// new name. The reason is made safe to draw, unless raw asks for it as the system
// said it, for a tooltip that makes it safe itself.
@(private)
record_how :: proc(gtx: ^ui.Ctx, a: query.Action, raw := false) -> string {
	switch {
	case a.failed && a.why != "":
		return trf(gtx, .Activity_Failed, a.why if raw else safe(gtx, a.why))
	case a.failed:
		return tr(.Failed)
	}
	switch a.kind {
	case .Trash:
		return tr(.Activity_Trashed)
	case .Delete:
		return tr(.Activity_Deleted)
	case .Empty_Trash:
		return tr(.Activity_Emptied)
	case .Rename:
		if a.renamed_to != "" {
			return trf(gtx, .Activity_Renamed, a.renamed_to)
		}
	}
	return ""
}
