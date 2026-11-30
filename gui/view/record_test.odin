package leita_view

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"

import "jm:timefmt"
import "jm:ui"
import "jm:ui/ops"
import "jm:ui/primer"
import "jm:ui/render"

import "../command"
import "../query"

@(private = "file")
Record_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
record_rig_open :: proc(r: ^Record_Rig, size := ops.Size{1000, 700}) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	r.m.generation = 1
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, size, fonts)
	ui.probe_deliver(
		&r.h.p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)
	ui.probe_advance(&r.h.p, 10, 1.0 / 60)
}

@(private = "file")
record_rig_close :: proc(r: ^Record_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

// recorded is the host answering the dialog with record, newest first.
@(private = "file")
recorded :: proc(r: ^Record_Rig, record: query.Record_Result) {
	ui.probe_deliver(&r.h.p, query.Record{}, record)
	ui.probe_advance(&r.h.p, 10, 1.0 / 60)
}

// Activity in the settings menu opens the record: three deletions are three rows,
// the newest on top, each with how it went where it did not simply work.
@(test)
the_record_lists_three_deletions_newest_first :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	testing.expect(t, choose(p, &r.m, "Activity"), "the menu has Activity")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, r.m.record_open, "the dialog opens")
	recorded(
		&r,
		{
			kept = true,
			actions = {
				{taken = 1_800_200_000, kind = .Delete, path = "/top/c/node_modules", bytes = 3_000_000},
				{
					taken = 1_800_100_000,
					kind = .Delete,
					path = "/top/b/target",
					bytes = 2_000_000,
					failed = true,
					why = "permission denied",
				},
				{taken = 1_800_000_000, kind = .Delete, path = "/top/a/.cache", bytes = 1_000_000},
			},
		},
	)

	newest, middle, oldest :=
		ui.probe_bounds(p, "/top/c/node_modules"),
		ui.probe_bounds(p, "/top/b/target"),
		ui.probe_bounds(p, "/top/a/.cache")
	testing.expect(t, newest.h > 0 && middle.h > 0 && oldest.h > 0, "three rows are drawn")
	testing.expect(t, newest.y < middle.y && middle.y < oldest.y, "newest first")
	testing.expect(t, ui.probe_tagged(p, record_time(1_800_200_000)), "when")
	testing.expect(t, ui.probe_tagged(p, "3.0 MB"), "how much")
	testing.expect(t, ui.probe_tagged(p, "Failed: permission denied"), "why it failed")
	testing.expect(t, !ui.probe_tagged(p, "Nothing has been"), "no empty state")
}

// Copy path puts the row's path on the clipboard.
@(test)
copy_path_puts_the_path_on_the_clipboard :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	r.m.record_open = true
	recorded(
		&r,
		{
			kept = true,
			actions = {
				{taken = 2, path = "/top/new", bytes = 20},
				{taken = 1, path = "/top/old", bytes = 10},
			},
		},
	)
	// The room the path is cut to leaves for Copy path is the room it takes.
	copy := ui.probe_bounds(p, "Copy path")
	testing.expectf(t, abs(copy.w - RECORD_COPY) < 0.5, "Copy path is %v wide", copy.w)
	testing.expect(t, ui.probe_click(p, "Copy path"), "the first row's Copy path")
	ui.probe_advance(p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_clipboard(p), "/top/new")
}

// With nothing recorded the dialog says so, and with no store it says that.
@(test)
an_empty_or_missing_record_says_so :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	r.m.record_open = true
	recorded(&r, {kept = true})
	testing.expect(t, ui.probe_tagged(p, tr(.Activity_Empty)), "the empty state")
	testing.expect(t, !ui.probe_tagged(p, tr(.Activity_Unavailable)), "a store, so no complaint")
	recorded(&r, {})
	testing.expect(t, ui.probe_tagged(p, tr(.Activity_Unavailable)), "no store")
	testing.expect(t, !ui.probe_tagged(p, tr(.Activity_Empty)), "and no empty state")
}

// Each row says what was done, so a move to the Trash, which can be put back, is
// told from a deletion, which cannot.
@(test)
each_row_says_what_was_done :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	r.m.record_open = true
	recorded(
		&r,
		{
			kept = true,
			actions = {
				{taken = 5, kind = .Trash, path = "/top/a", bytes = 9000},
				{taken = 4, kind = .Delete, path = "/top/b", bytes = 1},
				{taken = 3, kind = .Empty_Trash, path = "/top/c", bytes = 1},
				{taken = 2, kind = .Rename, path = "/top/d", bytes = 1, renamed_to = "/top/e"},
				{taken = 1, kind = .Trash, path = "/top/f", bytes = 9000, failed = true, why = "denied"},
			},
		},
	)
	testing.expect(t, ui.probe_tagged(p, "Moved to Trash. Still on disk until the Trash is emptied."))
	testing.expect(t, !ui.probe_tagged(p, "9.0 kB"), "a move to the Trash does not show its charged size as freed")
	testing.expect(t, ui.probe_tagged(p, "Deleted permanently"))
	testing.expect(t, ui.probe_tagged(p, "Emptied from Trash"))
	testing.expect(t, ui.probe_tagged(p, "Renamed to /top/e"))
	testing.expect(t, ui.probe_tagged(p, "Failed: denied"), "a failure says why, not that it was done")
}

// The rows start at the top of the dialog, under its title: no blank band stands
// above them, whatever their number.
@(test)
the_record_has_no_blank_band_above_its_rows :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	r.m.record_open = true
	recorded(
		&r,
		{
			kept = true,
			actions = {
				{taken = 3, path = "/top/a", bytes = 1},
				{taken = 2, path = "/top/b", bytes = 1},
				{taken = 1, path = "/top/c", bytes = 1},
			},
		},
	)
	dialog, first := ui.probe_bounds(p, "Activity"), ui.probe_bounds(p, "/top/a")
	testing.expect(t, dialog.h > 0 && first.h > 0, "the dialog and its first row are drawn")
	// Under the title sits the day's heading, a line of its own.
	testing.expectf(t, first.y - dialog.y < 100 + RECORD_ROW, "the first row is %v under the dialog's top", first.y - dialog.y)
	// And the dialog is no taller than its lines need: three rows and a heading.
	testing.expectf(t, dialog.h < 3 * RECORD_ROW + RECORD_HEAD + 160, "the dialog is %v tall", dialog.h)
}

// The first heading stands at the foot of a line shorter than a row, so no blank
// band separates it from the title's rule: its text starts within 16px of the
// list's top, which is a heading's line above the first row.
@(test)
the_first_heading_stands_close_to_the_top_of_the_list :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	now := noon_of(1_800_000_000)
	r.m.record_now = now
	r.m.record_open = true
	recorded(&r, {kept = true, actions = {{taken = now, path = "/top/a", bytes = 1}}})
	head, first := ui.probe_bounds(p, "Today"), ui.probe_bounds(p, "/top/a")
	testing.expect(t, head.h > 0 && first.h > 0, "the heading and its row are drawn")
	list_top := first.y - RECORD_HEAD - 8 // the row's text sits 8px into its line
	testing.expectf(t, head.y - list_top < 16, "the heading is %v under the list's top", head.y - list_top)
	testing.expect(t, head.y < first.y, "and over its row")
}

// Each kind of action has an icon of its own, and none of them is the red cross
// of a failure.
@(test)
each_kind_has_its_own_icon_and_none_is_an_error :: proc(t: ^testing.T) {
	seen: [dynamic]primer.Icon
	defer delete(seen)

	for k in query.Action_Kind {
		ic := record_kind_icon(k)
		testing.expectf(t, ic != .None && ic != .X_Circle_Fill && ic != .Stack_Remove, "%v has the icon %v", k, ic)
		testing.expectf(t, !slice.contains(seen[:], ic), "%v repeats the icon %v", k, ic)
		append(&seen, ic)
	}
}

// With no store the dialog names the file and the reason, and Try again asks the
// host to open it afresh.
@(test)
a_missing_record_names_the_store_and_offers_to_try_again :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	r.m.record_open = true
	recorded(&r, {store = "/data/leita/history.db", why = "unable to open database file"})
	testing.expect(t, ui.probe_tagged(p, tr(.Activity_Unavailable)))
	testing.expect(t, ui.probe_tagged(p, "/data/leita/history.db"), "the file")
	testing.expect(t, ui.probe_tagged(p, "unable to open database file"), "and why")
	testing.expect(t, sent(p, command.Reopen_History) == nil)
	testing.expect(t, ui.probe_click(p, "Try again"))
	_, asked := sent(p, command.Reopen_History).?
	testing.expect(t, asked, "Try again asks the host")
}

// noon_of is noon, local time, on the day unix falls in, so that a test names
// days the time zone it runs in cannot shift.
@(private)
noon_of :: proc(unix: i64, days_before := 0) -> i64 {
	p := timefmt.local_parts(time.unix(unix, 0))
	midnight := unix - i64(p.hour * 3600 + p.minute * 60 + p.second)
	return midnight + 12 * 3600 - i64(days_before) * 86_400
}

// forty is a record of forty actions, one an hour, newest first, in /top/p0 to
// /top/p39.
@(private = "file")
forty :: proc(now: i64) -> []query.Action {
	actions := make([]query.Action, 40, context.temp_allocator)
	for i in 0 ..< 40 {
		actions[i] = {
			taken = now - i64(i) * 3600,
			path  = fmt.tprintf("/top/p%d", i),
			bytes = u64(i + 1),
		}
	}
	return actions
}

// rows_drawn counts the rows of forty that are drawn.
@(private = "file")
rows_drawn :: proc(p: ^ui.Probe) -> (n: int) {
	for i in 0 ..< 40 {
		if ui.probe_tagged(p, fmt.tprintf("/top/p%d", i)) {
			n += 1
		}
	}
	return
}

// A long record shows RECORD_HEIGHT of lines at once and scrolls to the rest.
@(test)
a_long_record_is_capped_and_scrolls :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	now := noon_of(1_800_000_000)
	r.m.record_now = now
	r.m.record_open = true
	recorded(&r, {kept = true, actions = forty(now)})
	testing.expect(t, ui.probe_tagged(p, "/top/p0"), "the newest row is drawn")
	testing.expect(t, !ui.probe_tagged(p, "/top/p39"), "the oldest is not in view")
	// A heading and the rows under it make the lines; at most RECORD_HEIGHT fits.
	testing.expectf(t, rows_drawn(p) <= 8, "%d rows are drawn", rows_drawn(p))
	dialog := ui.probe_bounds(p, "Activity")
	testing.expectf(t, dialog.h < RECORD_HEIGHT + 200, "the dialog is %v tall", dialog.h)

	before := r.m.record_list.offset
	ui.probe_scroll_at(p, {dialog.x + dialog.w / 2, dialog.y + dialog.h / 2}, 100)
	ui.probe_advance(p, 5, 1.0 / 60)
	testing.expect(t, r.m.record_list.offset > before, "the list scrolls")
	testing.expect(t, ui.probe_tagged(p, "/top/p39"), "the oldest is in view at the end")
	testing.expect(t, !ui.probe_tagged(p, "/top/p0"), "and the newest is not")
	testing.expectf(t, rows_drawn(p) <= 8, "%d rows are drawn", rows_drawn(p))
	after := ui.probe_bounds(p, "Activity")
	testing.expectf(t, abs(after.h - dialog.h) < 2, "the dialog stays %v tall, is %v", dialog.h, after.h)
}

// At the end of a long record the last row is whole, and flush with the list's foot.
@(test)
the_last_row_of_a_long_record_is_whole_at_the_end :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	now := noon_of(1_800_000_000)
	r.m.record_now = now
	r.m.record_open = true
	recorded(&r, {kept = true, actions = forty(now)})
	dialog := ui.probe_bounds(p, "Activity")
	ui.probe_scroll_at(p, {dialog.x + dialog.w / 2, dialog.y + dialog.h / 2}, 1000)
	ui.probe_advance(p, 5, 1.0 / 60)
	last := ui.probe_bounds(p, "/top/p39")
	testing.expect(t, last.y >= dialog.y && last.y + last.h <= dialog.y + dialog.h, "the last row is inside the dialog")
	heads := 0
	for e in r.m.record_entries {
		heads += 1 if e.header else 0
	}
	content := f32(40) * RECORD_ROW + f32(heads) * RECORD_HEAD
	testing.expect_value(t, r.m.record_list.offset, content - RECORD_HEIGHT)
}

// The dialog keeps clear of the window's edges, at 800x600 as at any size.
@(test)
the_record_fits_a_small_window_with_a_margin :: proc(t: ^testing.T) {
	for size in ([]ops.Size{{800, 600}, {1280, 800}, {800, 400}}) {
		r: Record_Rig
		record_rig_open(&r, size)
		defer record_rig_close(&r)

		p := &r.h.p

		now := noon_of(1_800_000_000)
		r.m.record_now = now
		r.m.record_open = true
		recorded(&r, {kept = true, actions = forty(now)})
		dialog := ui.probe_bounds(p, "Activity")
		testing.expectf(t, dialog.h > 0, "the dialog is drawn at %v", size)
		testing.expectf(t, dialog.y >= 32, "%v: %v clear above", size, dialog.y)
		testing.expectf(
			t,
			size.y - (dialog.y + dialog.h) >= 32,
			"%v: %v clear below",
			size,
			size.y - (dialog.y + dialog.h),
		)
		close := ui.probe_bounds(p, "Close")
		testing.expectf(t, close.h > 0 && close.y + close.h <= size.y, "%v: Close is inside", size)
	}
}

// A heading names each day, Today and Yesterday by name, the rest by date; the
// rows under it carry the time alone.
@(test)
the_record_is_grouped_under_a_heading_for_each_day :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	now := noon_of(1_800_000_000)
	r.m.record_now = now
	r.m.record_open = true
	older := noon_of(now, 5)
	recorded(
		&r,
		{
			kept = true,
			actions = {
				{taken = now, path = "/top/a", bytes = 1},
				{taken = now - 3600, path = "/top/b", bytes = 1},
				{taken = noon_of(now, 1), path = "/top/c", bytes = 1},
				{taken = older, path = "/top/d", bytes = 1},
			},
		},
	)
	said := ui.probe_semantics(p, context.temp_allocator)
	y, mon, d := time.date(time.unix(record_day(older) * RECORD_DAY, 0))
	date := date_text(d, mon, fmt.tprint(y), .Date_Year)
	for name in ([]string{"Today", "Yesterday", date}) {
		testing.expectf(t, strings.contains(said, fmt.tprintf("heading \"%s\"", name)), "a heading says %q:\n%s", name, said)
	}
	a, b, c, dd := ui.probe_bounds(p, "/top/a"), ui.probe_bounds(p, "/top/b"), ui.probe_bounds(p, "/top/c"), ui.probe_bounds(p, "/top/d")
	today, yesterday := ui.probe_bounds(p, "Today"), ui.probe_bounds(p, "Yesterday")
	testing.expect(t, today.y < a.y && a.y < b.y && b.y < yesterday.y && yesterday.y < c.y, "under their headings")
	testing.expect(t, c.y < ui.probe_bounds(p, date).y && ui.probe_bounds(p, date).y < dd.y, "the date heads the older row")
	testing.expect(t, !ui.probe_tagged(p, "2027"), "no row repeats the date")
	testing.expect(t, ui.probe_tagged(p, record_time(now)), "a row has its time")
}

// record_entries puts one heading ahead of each run of a day, however many rows
// the day has, and record_day_text says Today, Yesterday and then the date by the
// clock it is given, not the wall's.
@(test)
entries_are_grouped_by_local_day_against_a_given_clock :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	gtx := ui.Ctx {
		shaper    = r.h.p.shaper,
		allocator = context.temp_allocator,
	}
	now := noon_of(1_800_000_000)
	actions := []query.Action {
		{taken = now},
		{taken = now - 1},
		{taken = noon_of(now, 1)},
		{taken = noon_of(now, 1) - 7200},
		{taken = noon_of(now, 2)},
	}
	entries: [dynamic]Record_Entry
	defer delete(entries)

	record_entries(&entries, actions)
	shape := make([dynamic]string, context.temp_allocator)
	for e in entries {
		append(&shape, "H" if e.header else "r")
	}
	testing.expect_value(t, strings.concatenate(shape[:], context.temp_allocator), "HrrHrrHr")
	testing.expect_value(t, record_day_text(entries[0].day, now), "Today")
	testing.expect_value(t, record_day_text(entries[3].day, now), "Yesterday")
	// A day later, the same days read a day older.
	testing.expect_value(t, record_day_text(entries[0].day, now + 86_400), "Yesterday")
	later := record_day_text(entries[0].day, now + 3 * 86_400)
	testing.expect(t, later != "Today" && later != "Yesterday", later)
	_ = gtx
}

// A failure carries an icon, which names itself Failed and describes the whole
// reason however it is cut, and frees nothing, so shows no size.
@(test)
a_failed_row_carries_an_icon_and_its_whole_reason :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	why := "permission denied: the file is in use by another process and the system refused to remove it, so it stays"
	now := noon_of(1_800_000_000)
	r.m.record_now = now
	r.m.record_open = true
	recorded(
		&r,
		{
			kept = true,
			actions = {
				{taken = now, kind = .Delete, path = "/top/ok", bytes = 2_000_000},
				{taken = now - 60, kind = .Delete, path = "/top/bad", bytes = 3_000_000, failed = true, why = why},
			},
		},
	)
	said := ui.probe_semantics(p, context.temp_allocator)
	icon := strings.index(said, `"Failed"`)
	testing.expectf(t, icon >= 0, "the failure icon is named:\n%s", said)
	line := said[max(icon, 0):]
	line = line[:max(strings.index(line, "\n"), 0)]
	testing.expectf(t, strings.contains(line, why), "it describes the whole reason: %s", line)
	testing.expect_value(t, strings.count(said, `"Failed"`), 1)
	// The icon is the row's left one, ahead of the path, not floating after it.
	path := strings.index(said, "/top/bad")
	testing.expectf(t, icon < path, "the icon (%d) comes before the path (%d):\n%s", icon, path, said)
	testing.expect(t, ui.probe_tagged(p, "2.0 MB"), "a success shows its size")
	testing.expect(t, !ui.probe_tagged(p, "3.0 MB"), "a failure freed nothing")
	testing.expect(t, ui.probe_tagged(p, "—"), "and shows a dash")
	// The line under the path says the reason, cut or not, and a cut one says the
	// whole in its description too.
	testing.expect(t, strings.contains(said, fmt.tprintf("Failed: %s", why)), "the whole reason is said")
}

// faded_count is how many draws of the frame are faded out entirely.
@(private = "file")
faded_count :: proc(p: ^ui.Probe) -> (n: int) {
	for d in ui.probe_current(p).draws {
		if d.fade >= 1 {
			n += 1
		}
	}
	return
}

// Copy path shows while the pointer is over its row and while the keyboard is on
// it, and Tab reaches it from the start though it is out of sight.
@(test)
copy_path_is_out_of_sight_until_the_row_is_in_use_and_tab_reaches_it :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	p := &r.h.p

	now := noon_of(1_800_000_000)
	r.m.record_now = now
	r.m.record_open = true
	recorded(
		&r,
		{
			kept = true,
			actions = {
				{taken = now, path = "/top/new", bytes = 20},
				{taken = now - 60, path = "/top/old", bytes = 10},
			},
		},
	)
	rest := faded_count(p)
	testing.expect(t, rest > 0, "at rest every Copy path is faded out")
	for i := 0; i < 20 && ui.probe_focus_name(p) != "Copy path"; i += 1 {
		ui.probe_key(p, .Tab)
		ui.probe_advance(p, 2, 1.0 / 60)
	}
	testing.expect_value(t, ui.probe_focus_name(p), "Copy path")
	testing.expectf(t, faded_count(p) < rest, "the focused row shows it: %d faded of %d", faded_count(p), rest)
	ui.probe_key(p, .Enter)
	ui.probe_advance(p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_clipboard(p), "/top/new")

	// The pointer over a row shows it as well.
	ui.probe_key(p, .Tab)
	ui.probe_key(p, .Tab)
	ui.probe_advance(p, 2, 1.0 / 60)
	away := ui.probe_bounds(p, "Close")
	ui.probe_move(p, away.x + 2, away.y + 2)
	ui.probe_advance(p, 4, 1.0 / 60)
	idle := faded_count(p)
	row := ui.probe_bounds(p, "/top/old")
	ui.probe_move(p, row.x + 20, row.y + 4)
	ui.probe_advance(p, 4, 1.0 / 60)
	testing.expectf(t, faded_count(p) < idle, "the pointer's row shows it: %d faded of %d", faded_count(p), idle)
}

// A path cut to its room keeps its folder whole beside its name.
@(test)
a_cut_path_keeps_its_folder_and_name :: proc(t: ^testing.T) {
	r: Record_Rig
	record_rig_open(&r)
	defer record_rig_close(&r)

	gtx := ui.Ctx {
		shaper    = r.h.p.shaper,
		allocator = context.temp_allocator,
	}
	path := "/home/someone/Documents/projects/leita/build/node_modules/pkg-0"
	cut := cut_path(&gtx, path, 260)
	testing.expect(t, cut != path && strings.has_suffix(cut, "/node_modules/pkg-0"), cut)
	testing.expect(t, strings.has_prefix(cut, "/home"), cut)
	// A path whose parent is long keeps it, and cuts the rest.
	long := "/a/b/c/a-very-long-parent-folder-name-indeed/file.txt"
	cut = cut_path(&gtx, long, 300)
	testing.expect(t, strings.has_suffix(cut, "/a-very-long-parent-folder-name-indeed/file.txt"), cut)
}
