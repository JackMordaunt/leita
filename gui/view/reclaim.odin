package leita_view

import "core:strings"
import "core:time"
import "core:unicode/utf8"

import "jm:ui"
import "jm:ui/design"
import "jm:ui/ops"
import "jm:ui/primer"
import tok "jm:ui/primer/tokens"

import "../../human"
import "../command"
import "../msg"
import "../query"

/*
Reclaim mode: what can be deleted under the directory shown to free space without
losing anything, grouped by why each is safe, with a selection and one Clean up.
The host finds the candidates (package reclaim) once the scan is over and deletes
only those; the view chooses among them and asks before anything goes.

Everything here is deleted for good, not moved to the Trash: moving it there
would free nothing, and it all comes back by itself. The Trash itself is a group
of its own, emptied by its own button.

What was touched in the last week starts unchosen: it is likely in use, and making
it again is the annoying case.
*/

// reclaim_panel is Reclaim mode in the chart's place.
@(private)
reclaim_panel :: proc(gtx: ^ui.Ctx, m: ^Model) {
	r, _ := ui.need(
		gtx,
		query.Reclaim{generation = m.generation, dir = m.dir},
		query.Reclaim_Result,
	)
	if r == nil || r.generation != m.generation || !r.ready {
		// Reclaim looks once the scan is over: say so only while one runs, not in
		// the moment after it, while the host is still looking.
		prog, _ := ui.need(gtx, query.Progress{}, query.Progress_Result)
		if ui.row(gtx, gap = 8, align = .Center) {
			primer.spinner(gtx, .Small, label = tr(.Looking))
			if prog != nil && prog.state == .Scanning {
				primer.text(gtx, tr(.Reclaim_After_Scan), color = primer.color(.Fg_Color_Muted))
			}
		}
		return
	}
	if len(r.groups) == 0 {
		primer.text(gtx, tr(.Reclaim_Nothing), weight = .Semibold)
		primer.text(gtx, tr(.Reclaim_Explains), .Small, color = primer.color(.Fg_Color_Muted))
		return
	}
	here := crumb_path(gtx, m.trail[:]) if len(m.trail) > 0 else ""
	// The header is the charged share, which stays in view. The caveat sits
	// behind the icon: a delete does not always free that share.
	if ui.row(gtx, gap = 4, align = .Center) {
		primer.text(gtx, trf(gtx, .Reclaim_Total, human.bytes(r.bytes)), weight = .Semibold)
		primer.icon_button(
			gtx,
			.Info,
			trf(gtx, .About, tr(.Reclaim_Info_Topic)),
			.Invisible,
			size = .Small,
			description = tr(.Reclaim_Info),
			tooltip_direction = .E,
		)
	}

	// The Trash is one thing with one action, so it stands above the list, always
	// in view, rather than at the end of it to be scrolled to.
	for g in r.groups {
		if g.trash {
			trash_row(gtx, m, g)
		}
	}

	// One list of rows, each group's header then its folders, of which only those
	// in view are laid out: a home holds hundreds.
	rows := make([dynamic]Reclaim_Row, gtx.allocator)
	for g, gi in r.groups {
		if g.trash {
			continue
		}
		append(&rows, Reclaim_Row{gi, -1})
		for _, ii in g.items {
			append(&rows, Reclaim_Row{gi, ii})
		}
	}
	list := Reclaim_List{m, r, rows[:], here}
	ui.flexible(gtx, 1)
	ui.list(gtx, &m.reclaim_scroll, len(rows), reclaim_row, &list)

	// The footer stays put under the list: what is chosen, and the one action.
	count, bytes := chosen_total(m, r)
	if ui.row(gtx, gap = 12, align = .Center) {
		ui.flexible(gtx, 1)
		primer.text(
			gtx,
			trf(gtx, .Reclaim_Chosen, count, human.bytes(bytes)),
			color = primer.color(.Fg_Color_Muted),
		)
		if primer.button(gtx, tr(.Clean_Up), .Danger, leading = .Trash, inactive = count == 0) &&
		   count > 0 {
			m.clean_open = true
		}
	}
}

// RECLAIM_ROW is the height of every row of the list, a header or a folder: a
// name over a caption, with room between.
RECLAIM_ROW :: f32(52)

// Reclaim_Row is one row of the list: group's header when item is -1, else one
// of its folders.
@(private)
Reclaim_Row :: struct {
	group, item: int,
}

@(private)
Reclaim_List :: struct {
	m:    ^Model,
	r:    ^query.Reclaim_Result,
	rows: []Reclaim_Row,
	here: string,
}

// reclaim_row draws row i of the list: a group's header with its total and why
// it is safe, or one folder with its size and when it was touched, its path cut
// in the middle to the room beside the size.
@(private)
reclaim_row :: proc(gtx: ^ui.Ctx, i: int, user: rawptr) {
	l := (^Reclaim_List)(user)
	m := l.m
	row := l.rows[i]
	g := l.r.groups[row.group]
	cs := gtx.constraints
	width := cs.max.x - PAD if ui.is_finite(cs.max.x) else 480
	if !ui.sized(gtx, {min = {cs.min.x, RECLAIM_ROW}, max = {cs.max.x, RECLAIM_ROW}}) {
		return
	}
	// Clear of the list's scroll bar.
	ui.inset(gtx, {right = PAD})

	if row.item >= 0 {
		it := g.items[row.item]
		size := human.bytes(it.bytes)
		room := width - SIZE_WIDTH - 12 - primer.CHOICE_BOX - primer.CHOICE_GAP
		if ui.row(gtx, gap = 12, align = .Center) {
			ui.flexible(gtx, 1)
			tick := is_chosen(m, it)
			shown := safe(gtx, relative_path(it.path, l.here))
			label := cut_path(gtx, shown, room)
			cut := label != shown
			// A path cut to its room says the whole in a tooltip, and to a reader
			// as its name; a path that fits says nothing more. The stack puts the
			// tooltip over the checkbox, not at the row's start.
			if ui.stack(gtx) {
				if primer.checkbox(
					gtx,
					&tick,
					label = label,
					caption = modified_caption(it),
					name = safe(gtx, it.path) if cut else "",
				) {
					m.reclaim_pick[it.node] = tick
				}
				if cut {
					primer.tooltip(gtx, raw_tip_text(gtx, it.path), ui.last_widget(gtx))
				}
			}
			size_cell(gtx, size)
		}
		return
	}

	total := human.bytes(g.bytes)
	if ui.row(gtx, gap = 12, align = .Center) {
		ui.flexible(gtx, 1)
		all, some := header_state(m, g)
		tick := all
		// Why it is safe sits behind the icon: a sentence among the folders
		// would be cut, or push them down.
		if ui.row(gtx, gap = 4, align = .Center) {
			if primer.checkbox(
				gtx,
				&tick,
				label = trf(gtx, .Reclaim_All, g.name),
				caption = g.gist,
				indeterminate = some,
			) {
				header_toggle(m, g)
			}
			reason_info(gtx, g)
		}
		size_cell(gtx, total, .Medium, .Semibold)
	}
}

// reason_info is the info icon that says why a group is safe to delete.
@(private)
reason_info :: proc(gtx: ^ui.Ctx, g: query.Reclaim_Group, loc := #caller_location) {
	primer.icon_button(
		gtx,
		.Info,
		trf(gtx, .About, g.name),
		.Invisible,
		size = .Small,
		description = g.reason,
		tooltip_direction = .E,
		loc = loc,
	)
}

// size_cell is a size right-aligned in the column the sizes of Reclaim share.
@(private)
size_cell :: proc(
	gtx: ^ui.Ctx,
	size: string,
	text_size := primer.Text_Size.Small,
	weight := primer.Text_Weight.Normal,
	color := ops.Color{},
) {
	if ui.sized(gtx, {min = {SIZE_WIDTH, 0}, max = {SIZE_WIDTH, ui.INF}}) {
		if ui.column(gtx, align = .End) {
			primer.text(gtx, size, text_size, weight, color = color)
		}
	}
}

// header_state is whether every folder of group g is chosen, and whether some are
// and some not, which the group's box shows as a dash.
@(private)
header_state :: proc(m: ^Model, g: query.Reclaim_Group) -> (all, some: bool) {
	chosen := 0
	for it in g.items {
		if is_chosen(m, it) {
			chosen += 1
		}
	}
	return chosen == len(g.items) && chosen > 0, chosen > 0 && chosen < len(g.items)
}

/*
header_toggle is a click on a group's box. It chooses the group's folders that are
not likely in use, leaving each of those that is, since deleting what is in use is
the case that costs something; and when every one of those is chosen already, it
clears the group instead. A group whose folders are all likely in use has no
other kind to choose, so a click there chooses them all and the next clears.
*/
@(private)
header_toggle :: proc(m: ^Model, g: query.Reclaim_Group) {
	idle := 0
	for it in g.items {
		if !it.recent {
			idle += 1
		}
	}
	chosen_all := true
	for it in g.items {
		if (idle == 0 || !it.recent) && !is_chosen(m, it) {
			chosen_all = false
		}
	}
	for it in g.items {
		if chosen_all {
			m.reclaim_pick[it.node] = false
		} else if idle == 0 || !it.recent {
			m.reclaim_pick[it.node] = true
		}
	}
}

// trash_row is the Trash: what it holds, why emptying it is safe, and the button
// that empties it. Its size and its button share one right edge, the list's, so
// the sizes of Reclaim line up under it.
@(private)
trash_row :: proc(gtx: ^ui.Ctx, m: ^Model, g: query.Reclaim_Group) {
	total := human.bytes(g.bytes)
	// Clear of the list's scroll bar, as the rows under it are.
	if ui.inset(gtx, {right = PAD}) {
		if ui.row(gtx, gap = 12, align = .Start) {
			ui.flexible(gtx, 1)
			if ui.column(gtx, gap = 2) {
				if ui.row(gtx, gap = 4, align = .Center) {
					primer.text(gtx, g.name, weight = .Semibold)
					reason_info(gtx, g)
				}
				if g.gist != "" {
					primer.text(gtx, g.gist, .Small, color = primer.color(.Fg_Color_Muted))
				}
			}
			if ui.column(gtx, gap = 4, align = .End) {
				size_cell(gtx, total, .Medium, .Semibold)
				if primer.button(gtx, tr(.Empty_Trash), .Danger, leading = .Trash) {
					m.trash_node, m.trash_bytes, m.empty_open = g.items[0].node, g.bytes, true
				}
			}
		}
	}
}

// text_width is how wide s is set in size and weight.
@(private)
text_width :: proc(
	gtx: ^ui.Ctx,
	s: string,
	size := primer.Text_Size.Medium,
	weight := primer.Text_Weight.Normal,
) -> f32 {
	st := primer.text_style(size, weight)
	return design.layout_style(gtx, s, st, primer.font_for(gtx, st.weight)).width
}

/*
cut_path is path, or when it is wider than room, cut short so it fits: its last
name kept whole, since that names the folder, and the folder it is in too where
they fit, and the way to them cut in the middle, by letters rather than names,
since the names above are what tell one folder from another of the same name.
Bisects on the letters kept. It measures at size, which
is the size the path is drawn in.
*/
@(private)
cut_path :: proc(
	gtx: ^ui.Ctx,
	path: string,
	room: f32,
	separators := SEPARATORS,
	size := primer.Text_Size.Medium,
) -> string {
	st := primer.text_style(size)
	fits :: proc(gtx: ^ui.Ctx, s: string, st: tok.Type_Style, room: f32) -> bool {
		return design.layout_style(gtx, s, st, primer.font_for(gtx, st.weight)).width <= room
	}
	if !ui.is_finite(room) || fits(gtx, path, st, room) {
		return path
	}
	at := strings.last_index_any(path, separators)
	if at <= 0 {
		return middle_cut(gtx, path, st, room)
	}
	way, last := path[:at], path[at:]
	// The name and the folder it is in are what tell one path from another, so
	// they are kept whole where they fit, and the cut falls earlier in the path.
	if before := strings.last_index_any(way, separators); before > 0 {
		keep := strings.concatenate({"…", path[before:]}, gtx.allocator)
		if fits(gtx, keep, st, room) {
			way, last = path[:before], path[before:]
		}
	}
	cut :: proc(gtx: ^ui.Ctx, way, last: string, keep: int) -> string {
		head := keep / 2
		tail := len(way) - (keep - head)
		for head > 0 && !utf8.rune_start(way[head]) {
			head -= 1
		}
		for tail < len(way) && !utf8.rune_start(way[tail]) {
			tail += 1
		}
		return strings.concatenate({way[:head], "…", way[tail:], last}, gtx.allocator)
	}
	if !fits(gtx, cut(gtx, way, last, 0), st, room) {
		return strings.concatenate({"…", last}, gtx.allocator)
	}
	lo, hi := 0, len(way) // lo letters fit, hi do not
	for hi - lo > 1 {
		mid := (lo + hi) / 2
		if fits(gtx, cut(gtx, way, last, mid), st, room) {
			lo = mid
		} else {
			hi = mid
		}
	}
	return cut(gtx, way, last, lo)
}

// is_chosen is whether a candidate is in the selection: what the person chose, or
// at first, chosen unless recently touched.
@(private)
is_chosen :: proc(m: ^Model, it: query.Candidate) -> bool {
	if picked, ok := m.reclaim_pick[it.node]; ok {
		return picked
	}
	return !it.recent
}

// chosen_total is how many candidates are chosen, outside the Trash, and what
// they hold.
@(private)
chosen_total :: proc(m: ^Model, r: ^query.Reclaim_Result) -> (count: int, bytes: u64) {
	for g in r.groups {
		if g.trash {
			continue
		}
		for it in g.items {
			if is_chosen(m, it) {
				count += 1
				bytes += it.bytes
			}
		}
	}
	return
}

// CLEAN_LISTED is how many paths the Clean up confirmation names, the rest
// counted; the body scrolls, so this keeps the frame's work bounded, not the
// list short.
CLEAN_LISTED :: 100

// CLEAN_HEIGHT is how tall the list of paths is at most while the dialog floats,
// and CLEAN_FLOOR the least it is kept to in a short window: three rows.
CLEAN_HEIGHT :: f32(360)
CLEAN_FLOOR :: f32(72)

// CLEAN_ROOM is the width a path has in the confirmation: the dialog's, less the
// padding of its body and the scroll bar.
CLEAN_ROOM :: f32(480 - 2 * 16 - 12) - SIZE_WIDTH - 12

// clean_dialog asks before the chosen candidates are deleted for good, naming
// each by its path: a count and a size alone say nothing of what is about to go.
@(private)
clean_dialog :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Reclaim_Result) {
	count, bytes := chosen_total(m, r)
	cancel, confirm := false, false
	buttons := [2]primer.Dialog_Button {
		{content = tr(.Cancel), auto_focus = true, clicked = &cancel},
		{content = tr(.Delete), type = .Danger, clicked = &confirm},
	}
	if primer.dialog(
		gtx,
		&m.clean_open,
		trf(gtx, .Delete_Title, count),
		footer = buttons[:],
		width = .Large,
		narrow = .Fullscreen,
	) {
		// The warning and the sum it frees stay put: only the paths scroll, in a
		// list the window's height caps, so that neither sits in a scroll box.
		ui.column(gtx, gap = gap_in(gtx, 8), align = .Fill)
		if ui.column(gtx, gap = 4, align = .Fill) {
			// The warning first and short: this is not the Trash.
			primer.text(gtx, tr(.Delete_Body))
			primer.text(
				gtx,
				trf(gtx, .Delete_Charged, human.bytes(bytes)),
				.Small,
				color = primer.color(.Fg_Color_Muted),
			)
		}

		room := pinned_room(gtx, ui.last_widget(gtx).size.y + gap_in(gtx, 8), CLEAN_HEIGHT, CLEAN_FLOOR)
		if ui.sized(gtx, {max = {0, room}}) {
			ui.scroll_box(gtx, fit = true)
			ui.column(gtx, gap = 4, align = .Fill)

			listed := 0
			for g in r.groups {
				if g.trash {
					continue
				}
				for it in g.items {
					if !is_chosen(m, it) || listed == CLEAN_LISTED {
						continue
					}
					path := cut_path(gtx, safe(gtx, it.path), CLEAN_ROOM)
					if ui.row(gtx, gap = 12, align = .Center) {
						ui.flexible(gtx, 1)
						primer.text(gtx, path, .Small, color = primer.color(.Fg_Color_Muted))
						size_cell(gtx, human.bytes(it.bytes), color = primer.color(.Fg_Color_Muted))
					}
					listed += 1
				}
			}
			if count > listed {
				primer.text(gtx, trf(gtx, .Delete_More, count - listed), .Small)
			}
		}
	}
	if cancel {
		m.clean_open = false
	}
	if confirm {
		m.clean_open = false
		clean_chosen(gtx, m, r)
	}
}

// clean_chosen sends the chosen candidates to be deleted, in the batches a Clean
// can carry.
@(private)
clean_chosen :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Reclaim_Result) {
	batch := command.Clean {
		generation = m.generation,
	}
	for g in r.groups {
		if g.trash {
			continue
		}
		for it in g.items {
			if !is_chosen(m, it) {
				continue
			}
			batch.nodes[batch.count] = it.node
			batch.count += 1
			if batch.count == len(batch.nodes) {
				ui.command(gtx, command.Command(batch))
				batch.count = 0
			}
		}
	}
	if batch.count > 0 {
		ui.command(gtx, command.Command(batch))
	}
}

// reclaim_dialogs ask before anything is deleted, saying it is for good. They are
// drawn with the window's other dialogs, over everything, not in the panel.
@(private)
reclaim_dialogs :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if m.mode != .Reclaim {
		m.clean_open, m.empty_open = false, false
		return
	}
	r, _ := ui.need(
		gtx,
		query.Reclaim{generation = m.generation, dir = m.dir},
		query.Reclaim_Result,
	)
	if r == nil || r.generation != m.generation || !r.ready {
		return
	}
	clean_dialog(gtx, m, r)

	trash := primer.confirmation_dialog(
		gtx,
		&m.empty_open,
		tr(.Empty_Title),
		trf(gtx, .Empty_Body, human.bytes(m.trash_bytes)),
		confirm_content = tr(.Empty),
		confirm_type = .Danger,
	)
	if trash == .Confirm {
		ui.command(
			gtx,
			command.Command(
				command.Empty_Trash{entry = {generation = m.generation, node = m.trash_node}},
			),
		)
	}
}

// SEPARATORS are what separate a candidate's names: Reclaim joins them with the
// scan's separator, \ on Windows, and a path given on the command line may
// carry / there too.
@(private)
SEPARATORS :: `\/` when ODIN_OS == .Windows else "/"

// relative_path is path from under here, the directory shown, or path whole.
@(private)
relative_path :: proc(path, here: string, separators := SEPARATORS) -> string {
	if here != "" &&
	   strings.has_prefix(path, here) &&
	   len(path) > len(here) + 1 &&
	   strings.index_byte(separators, path[len(here)]) >= 0 {
		return path[len(here) + 1:]
	}
	return path
}

// modified_caption says when a candidate was last touched, and that a recent one
// is left unchosen.
@(private)
modified_caption :: proc(it: query.Candidate) -> string {
	if it.modified <= 0 {
		return ""
	}
	when_ := ago(time.time_to_unix(time.now()) - it.modified)
	return msg.trf(current(), .Modified_Recent if it.recent else .Modified, when_)
}

// ago is a span of seconds in the past, in words, in the temp allocator.
ago :: proc(seconds: i64) -> string {
	day :: 24 * 60 * 60
	switch {
	case seconds < day:
		return tr(.Ago_Today)
	case seconds < 2 * day:
		return tr(.Ago_Yesterday)
	case seconds < 60 * day:
		return msg.trf(current(), .Ago_Days, int(seconds / day))
	case seconds < 2 * 365 * day:
		return msg.trf(current(), .Ago_Months, int(seconds / (30 * day)))
	}
	return msg.trf(current(), .Ago_Years, int(seconds / (365 * day)))
}
