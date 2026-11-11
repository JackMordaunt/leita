package leita_view

import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../query"

@(private = "file")
Record_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
record_rig_open :: proc(r: ^Record_Rig) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	r.m.generation = 1
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, {1000, 700}, fonts)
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
				{taken = 1_800_200_000, path = "/top/c/node_modules", bytes = 3_000_000},
				{
					taken = 1_800_100_000,
					path = "/top/b/target",
					bytes = 2_000_000,
					failed = true,
					why = "permission denied",
				},
				{taken = 1_800_000_000, path = "/top/a/.cache", bytes = 1_000_000},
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
				{taken = 5, kind = .Trash, path = "/top/a", bytes = 1},
				{taken = 4, kind = .Delete, path = "/top/b", bytes = 1},
				{taken = 3, kind = .Empty_Trash, path = "/top/c", bytes = 1},
				{taken = 2, kind = .Rename, path = "/top/d", bytes = 1, renamed_to = "/top/e"},
				{taken = 1, kind = .Trash, path = "/top/f", bytes = 1, failed = true, why = "denied"},
			},
		},
	)
	testing.expect(t, ui.probe_tagged(p, "Moved to Trash"))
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
	testing.expectf(t, first.y - dialog.y < 100, "the first row is %v under the dialog's top", first.y - dialog.y)
	// And the dialog is no taller than its rows need.
	testing.expectf(t, dialog.h < 3 * RECORD_ROW + 160, "the dialog is %v tall", dialog.h)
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
