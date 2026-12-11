package leita_view

import "core:math"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../query"

// The keyboard's route to an item's actions. With focus on a Contents row, a
// Largest-files row, a search hit or a chart item, Shift+F10 and the Menu key
// open the entry menu at the item with focus in it (Escape gives focus back
// to the item), Delete asks to move the item to the Trash and F2 to rename it.

@(private = "file")
Item_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
TOP, DOCS, NOTES, MOVIE :: u32(1), u32(2), u32(6), u32(5)

@(private = "file")
item_rig_open :: proc(r: ^Item_Rig, mode := Mode.Sunburst, size := ops.Size{1000, 700}) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	r.m.mode = mode

	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, size, fonts)
	item_feed(&r.h.p)
	ui.probe_advance(&r.h.p, 60, 1.0 / 60)
}

// item_feed answers the scan, the chart, the contents list and the largest
// files. A narrow window does not ask for the list until Show contents, and an
// answer nobody asks for is dropped, so the list is fed again when it is shown.
@(private = "file")
item_feed :: proc(p: ^ui.Probe) {
	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result{generation = 1, state = .Done, target = "/top"},
	)

	arcs := []query.Arc {
		{
			node = DOCS,
			name = "docs",
			bytes = 50,
			directory = true,
			depth = 1,
			sweep = 0.5,
			up = -1,
			was = -1,
		},
		{
			node = MOVIE,
			name = "movie.mkv",
			bytes = 30,
			depth = 1,
			start = 0.5,
			sweep = 0.3,
			up = -1,
			was = -1,
		},
		{
			node = NOTES,
			name = "notes.txt",
			bytes = 20,
			depth = 1,
			start = 0.8,
			sweep = 0.2,
			up = -1,
			was = -1,
		},
	}
	ui.probe_deliver(
		p,
		query.Rings{generation = 1, dir = query.ROOT},
		query.Rings_Result {
			generation = 1,
			dir = TOP,
			crumbs = {{TOP, "/top"}},
			bytes = 100,
			was = -1,
			arcs = arcs,
		},
	)

	entries := []query.Entry {
		{node = DOCS, name = "docs", bytes = 50, directory = true, was = -1},
		{node = MOVIE, name = "movie.mkv", bytes = 30, was = -1},
		{node = NOTES, name = "notes.txt", bytes = 20, was = -1},
	}
	ui.probe_deliver(
		p,
		query.Listing{generation = 1, dir = query.ROOT},
		query.Listing_Result {
			generation = 1,
			dir = TOP,
			crumbs = {{TOP, "/top"}},
			bytes = 100,
			was = -1,
			entries = entries,
		},
	)

	files := []query.File {
		{node = MOVIE, parent = TOP, path = "/top/take.mkv", bytes = 30, was = -1},
	}
	ui.probe_deliver(p, query.Largest{generation = 1}, query.Largest_Result{files = files})
}

@(private = "file")
item_rig_close :: proc(r: ^Item_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

@(private = "file")
run_item_frames :: proc(p: ^ui.Probe) {
	ui.probe_advance(p, 4, 1.0 / 60)
}

// tab_to tabs until the area tagged name holds focus.
@(private = "file")
tab_to :: proc(p: ^ui.Probe, name: string) -> bool {
	for _ in 0 ..< 60 {
		if ui.probe_focus_name(p) == name {
			return true
		}
		ui.probe_key(p, .Tab)
		run_item_frames(p)
	}
	return false
}

// tab_to_row Tabs to the list whose first row is first, which is one Tab stop,
// then walks it with Down to the row named name.
@(private = "file")
tab_to_row :: proc(p: ^ui.Probe, first, name: string) -> bool {
	if !tab_to(p, first) {
		return false
	}
	for _ in 0 ..< 10 {
		if ui.probe_focus_name(p) == name {
			return true
		}
		ui.probe_key(p, .Down)
		run_item_frames(p)
	}
	return false
}

// check_menu_by_key opens the menu with key and mods, checks it names item's node
// with focus in it, and closes it, checking that focus is back on the item.
@(private = "file")
check_menu_by_key :: proc(
	t: ^testing.T,
	m: ^Model,
	p: ^ui.Probe,
	key: ui.Key,
	mods: ui.Mods,
	item: string,
	node: u32,
) {
	ui.probe_key(p, key, mods)
	run_item_frames(p)
	testing.expectf(t, m.menu_open, "%v opens the menu of %s", key, item)
	testing.expect_value(t, m.target.node, node)
	testing.expect(t, ui.probe_tagged(p, "Locate"), "the entry menu is drawn")
	testing.expect_value(t, ui.probe_focus_name(p), "Open file")

	ui.probe_key(p, .Escape)
	run_item_frames(p)
	testing.expect(t, !m.menu_open, "Escape closes it")
	if item != "" {
		testing.expect_value(t, ui.probe_focus_name(p), item)
	}
}

// rename_by_key checks F2 on the focused item, then closes the question.
@(private = "file")
rename_by_key :: proc(t: ^testing.T, m: ^Model, p: ^ui.Probe, node: u32) {
	ui.probe_key(p, .F2)
	run_item_frames(p)
	testing.expect(t, m.rename_open, "F2 opens Rename")
	testing.expect_value(t, m.target.node, node)

	ui.probe_key(p, .Escape)
	run_item_frames(p)
	testing.expect(t, !m.rename_open, "Escape closes it")
}

// trash_by_key checks Delete on the focused item, then closes the question.
@(private = "file")
trash_by_key :: proc(t: ^testing.T, m: ^Model, p: ^ui.Probe, node: u32) {
	ui.probe_key(p, .Delete)
	run_item_frames(p)
	testing.expect(t, m.trash_open, "Delete opens the Move to Trash question")
	testing.expect_value(t, m.target.node, node)

	ui.probe_key(p, .Escape)
	run_item_frames(p)
	testing.expect(t, !m.trash_open, "Escape closes it")
}

@(test)
a_contents_row_takes_the_item_keys :: proc(t: ^testing.T) {
	r: Item_Rig
	item_rig_open(&r)
	defer item_rig_close(&r)

	p := &r.h.p
	testing.expect(t, tab_to_row(p, "docs", "notes.txt"), "Tab reaches the row")
	check_menu_by_key(t, &r.m, p, .F10, {.Shift}, "notes.txt", NOTES)
	check_menu_by_key(t, &r.m, p, .Menu, {}, "notes.txt", NOTES)
	rename_by_key(t, &r.m, p, NOTES)
	testing.expect_value(t, ui.probe_focus_name(p), "notes.txt") // focus comes back to the row
	trash_by_key(t, &r.m, p, NOTES)
}

@(test)
a_largest_files_row_takes_the_item_keys :: proc(t: ^testing.T) {
	r: Item_Rig
	item_rig_open(&r)
	defer item_rig_close(&r)

	p := &r.h.p
	testing.expect(t, tab_to(p, "take.mkv"), "Tab reaches the row")
	check_menu_by_key(t, &r.m, p, .F10, {.Shift}, "take.mkv", MOVIE)
	check_menu_by_key(t, &r.m, p, .Menu, {}, "take.mkv", MOVIE)
	rename_by_key(t, &r.m, p, MOVIE)
	testing.expect(t, tab_to(p, "take.mkv"), "focus comes back to the row")
	trash_by_key(t, &r.m, p, MOVIE)
}

// A key the item does not take stays the item's: Delete with Shift is nothing.
@(test)
a_modified_key_is_not_an_item_key :: proc(t: ^testing.T) {
	r: Item_Rig
	item_rig_open(&r)
	defer item_rig_close(&r)

	p := &r.h.p
	testing.expect(t, tab_to_row(p, "docs", "notes.txt"))
	ui.probe_key(p, .Delete, {.Shift})
	ui.probe_key(p, .F10)
	run_item_frames(p)
	testing.expect(t, !r.m.trash_open && !r.m.menu_open)
}

// pick_arc moves the chart's pick to node, from a focused chart.
@(private = "file")
pick_arc :: proc(t: ^testing.T, r: ^Item_Rig, first: string, node: u32) {
	p := &r.h.p
	testing.expect(t, tab_to(p, first), "Tab reaches the chart")

	for _ in 0 ..< 4 {
		if r.m.chart_pick == node {
			break
		}
		ui.probe_key(p, .Right)
		run_item_frames(p)
	}

	testing.expect_value(t, r.m.chart_pick, node)
}

@(test)
a_picked_sunburst_arc_takes_the_item_keys :: proc(t: ^testing.T) {
	r: Item_Rig
	item_rig_open(&r)
	defer item_rig_close(&r)

	p := &r.h.p
	pick_arc(t, &r, "arc docs", MOVIE)
	check_menu_by_key(t, &r.m, p, .F10, {.Shift}, "arc docs", MOVIE)
	// The menu stands at the arc, in the middle of the movie's.
	pick_arc(t, &r, "arc docs", MOVIE)
	ui.probe_key(p, .Menu)
	run_item_frames(p)
	at, _ := ui.probe_center(p, "Locate")
	box := ui.probe_bounds(p, "Sunburst chart")
	b := burst_of(box.w)
	turn := angle(0.65)
	mid := b.hub + b.ring * 0.5
	arc := ops.Point {
		box.x + b.center.x + mid * math.cos(turn),
		box.y + b.center.y + mid * math.sin(turn),
	}
	testing.expectf(
		t,
		abs(at.x - arc.x) < 150 && abs(at.y - arc.y) < 150,
		"the menu stands by the arc: %v, %v",
		at,
		arc,
	)
	ui.probe_key(p, .Escape)
	run_item_frames(p)
	pick_arc(t, &r, "arc docs", MOVIE)
	rename_by_key(t, &r.m, p, MOVIE)
	pick_arc(t, &r, "arc docs", MOVIE)
	trash_by_key(t, &r.m, p, MOVIE)
}

@(test)
a_picked_treemap_box_takes_the_item_keys :: proc(t: ^testing.T) {
	r: Item_Rig
	item_rig_open(&r, .Treemap)
	defer item_rig_close(&r)

	p := &r.h.p
	pick_arc(t, &r, "Treemap chart", MOVIE)
	testing.expect_value(t, r.m.chart_pick, MOVIE)
	check_menu_by_key(t, &r.m, p, .F10, {.Shift}, "Treemap chart", MOVIE)
	pick_arc(t, &r, "Treemap chart", MOVIE)
	rename_by_key(t, &r.m, p, MOVIE)
	pick_arc(t, &r, "Treemap chart", MOVIE)
	trash_by_key(t, &r.m, p, MOVIE)
}

@(test)
a_search_hit_takes_the_item_keys :: proc(t: ^testing.T) {
	r: Item_Rig
	item_rig_open(&r)
	defer item_rig_close(&r)

	p := &r.h.p
	open_search(&r.m)
	run_item_frames(p)
	ui.probe_type(p, "main")
	run_item_frames(p)
	marks := []query.Mark{{9, 13}}
	hits := []query.Hit {
		{
			node = NOTES,
			parent = TOP,
			path = "/top/main.txt",
			name_at = 5,
			marks = marks,
			bytes = 20,
		},
	}
	ui.probe_deliver(
		p,
		query.Search{generation = 1, term = "main"},
		query.Search_Result {
			generation = 1,
			term = "main",
			total = 1,
			hits = hits,
			complete = true,
		},
	)
	run_item_frames(p)
	ui.probe_key(p, .Down)
	run_item_frames(p)
	testing.expect_value(t, ui.probe_focus_name(p), "main.txt")
	check_menu_by_key(t, &r.m, p, .F10, {.Shift}, "main.txt", NOTES)
	rename_by_key(t, &r.m, p, NOTES)
	ui.probe_key(p, .Down)
	run_item_frames(p)
	trash_by_key(t, &r.m, p, NOTES)
}

// Copy path writes the entry's whole path and nothing else. The menu shot is
// taken while Copy path is open, at the desktop size and at the narrow one.
@(test)
//review:ignore test-no-assertion the assertions are in copy_path_check, which each size runs
copy_path_copies_the_row_and_can_be_seen :: proc(t: ^testing.T) {
	shots := [2]struct {
		size: ops.Size,
		path: string,
	} {
		{{1000, 700}, "build/test/leita-free-menu-desktop.png"},
		{{480, 360}, "build/test/leita-free-menu-narrow.png"},
	}
	for shot, i in shots {
		copy_path_check(t, shot.size, shot.path, click = i == 0)
	}
}

@(private = "file")
copy_path_check :: proc(t: ^testing.T, size: ops.Size, path: string, click: bool) {
	r: Item_Rig
	item_rig_open(&r, size = size)
	defer item_rig_close(&r)

	p := &r.h.p
	// A narrow window folds the list away. Show contents is how it is reached.
	// While it was folded the list was not asking, so its answer was dropped.
	if ui.probe_tagged(p, "Show contents") {
		testing.expect(t, ui.probe_click(p, "Show contents"), "Show contents")
		ui.probe_advance(p, 4, 1.0 / 60)
		item_feed(p)
		ui.probe_advance(p, 4, 1.0 / 60)
	}
	testing.expect(t, tab_to_row(p, "docs", "notes.txt"), "Tab reaches notes.txt")
	ui.probe_key(p, .Menu)
	run_item_frames(p)
	testing.expect(t, r.m.menu_open, "the entry menu is open")
	testing.expect(t, ui.probe_tagged(p, "Copy path"), "the menu offers Copy path")
	testing.expect(t, render.headless_png(&r.h, path), path)
	if !click {
		return
	}
	testing.expect(t, ui.probe_click(p, "Copy path"), "Copy path")
	ui.probe_advance(p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_clipboard(p), "/top/notes.txt")
	testing.expect(t, !r.m.menu_open, "choosing Copy path closes the menu")
}
