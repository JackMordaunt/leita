package leita_view

import "core:fmt"
import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../query"

@(private = "file")
Reclaim_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
reclaim_open :: proc(r: ^Reclaim_Rig) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	r.m.mode = .Reclaim
	r.m.generation = 1
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, {1000, 700}, fonts)
	scanned(r, 1, 2)
}

@(private = "file")
reclaim_close :: proc(r: ^Reclaim_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

// scanned is the host saying scan generation is done and Reclaim has found n
// folders under /top, named for the generation.
@(private = "file")
scanned :: proc(r: ^Reclaim_Rig, generation: u32, n: int) {
	items := make([]query.Candidate, n, context.temp_allocator)
	for &it, i in items {
		it = {
			node  = u32(i + 1),
			path  = fmt.tprintf("/top/g%d/project%d/node_modules", generation, i),
			bytes = 4096,
		}
	}
	groups := []query.Reclaim_Group {
		{
			name = "Dependencies",
			reason = "Installed again.",
			gist = "Rebuilds itself from the project",
			items = items,
			bytes = u64(4096 * n),
		},
		{
			name = "Trash",
			reason = "Already deleted.",
			gist = "Files you already deleted",
			trash = true,
			items = items[:1],
			bytes = 4096,
		},
	}
	ui.probe_deliver(
		&r.h.p,
		query.Progress{},
		query.Progress_Result{generation = generation, state = .Done, target = "/top"},
	)
	ui.probe_deliver(
		&r.h.p,
		query.Reclaim{generation = generation, dir = query.ROOT},
		query.Reclaim_Result{generation = generation, ready = true, groups = groups, bytes = 8192},
	)
	ui.probe_advance(&r.h.p, 10, 1.0 / 60)
}

// Clean up names the folders it will delete, by path, and Delete sends them.
@(test)
clean_up_confirmation_lists_the_paths_and_deletes_them :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p

	testing.expect(t, ui.probe_click(p, "Clean up"), "the panel's Clean up")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, r.m.clean_open, "the confirmation opens")
	testing.expect(t, ui.probe_tagged(p, "/top/g1/project0/node_modules"), "the first path")
	testing.expect(t, ui.probe_tagged(p, "/top/g1/project1/node_modules"), "the second path")
	// Each stands on a line of its own under the warning, not drawn over it.
	body, has_body := last_tag(p, "Deleted permanently")
	first, has_first := last_tag(p, "/top/g1/project0/node_modules")
	second, has_second := last_tag(p, "/top/g1/project1/node_modules")
	testing.expect(t, has_body && has_first && has_second, "the warning and both paths")
	testing.expect(t, below(body, first), "the first path is under the warning")
	testing.expect(t, below(first, second), "the second path is under the first")

	testing.expect(t, ui.probe_click_top(p, "Delete"), "the dialog's Delete")
	clean, sent_clean := sent(p, command.Clean).?
	testing.expect(t, sent_clean, "Delete sends the batch")
	testing.expect_value(t, clean.count, 2)
	testing.expect_value(t, clean.generation, 1)
	testing.expect(t, !r.m.clean_open, "and the dialog closes")
}

// A long list is cut to what the dialog names and the rest counted.
@(test)
clean_up_confirmation_counts_what_it_does_not_list :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p

	scanned(&r, 1, CLEAN_LISTED + 5)
	testing.expect(t, ui.probe_click(p, "Clean up"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "and 5 more folders"), "the rest are counted")
	// The list scrolls; the buttons stay in the window.
	for name in ([2]string{"Delete", "Cancel"}) {
		b := ui.probe_bounds(p, name)
		testing.expectf(t, b.h > 0 && b.y + b.h <= p.size.y, "%s is in the window: %v", name, b)
	}
	testing.expect(t, ui.probe_click_top(p, "Delete"))
	clean, _ := sent(p, command.Clean).?
	testing.expect_value(t, clean.count, CLEAN_LISTED + 5) // all are deleted, not only the listed
}

// A new scan closes the Clean up and Empty Trash confirmations: their Delete
// would act on the new scan's default selection, which was never shown.
@(test)
a_new_scan_closes_the_delete_confirmations :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p

	testing.expect(t, ui.probe_click(p, "Clean up"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, r.m.clean_open)
	r.m.empty_open, r.m.trash_node, r.m.trash_bytes = true, 1, 4096

	scanned(&r, 2, 3)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !r.m.clean_open, "Clean up is closed")
	testing.expect(t, !r.m.empty_open, "Empty Trash is closed")
	testing.expect_value(t, r.m.trash_node, 0)
	testing.expect_value(t, r.m.trash_bytes, 0)
	testing.expect(t, !ui.probe_click_top(p, "Delete"), "no Delete to press")
	testing.expect(t, !ui.probe_click_top(p, "Empty"), "no Empty to press")
	testing.expect(t, sent(p, command.Clean) == nil, "nothing is deleted")
	testing.expect(t, sent(p, command.Empty_Trash) == nil, "nothing is emptied")
}

// A candidate is named from under the folder shown, on the separator the scan
// joined it with.
@(test)
a_candidate_is_named_from_the_folder_shown :: proc(t: ^testing.T) {
	testing.expect_value(t, relative_path("/r/web/node_modules", "/r"), "web/node_modules")
	testing.expect_value(t, relative_path("/rx/web", "/r"), "/rx/web")
	// A Windows path on its own separator, whatever the host: the scan joins
	// with \ there, and a path from the command line may carry / too.
	win := `\/`
	testing.expect_value(t, relative_path(`C:\r\web\node_modules`, `C:\r`, win), `web\node_modules`)
	testing.expect_value(t, relative_path(`C:\r/web\node_modules`, `C:\r`, win), `web\node_modules`)
	testing.expect_value(t, relative_path(`C:\rx\web`, `C:\r`, win), `C:\rx\web`)
}

// A path cut to its room keeps its last name whole on a Windows separator too,
// where it would be cut mid-name were only "/" a separator.
@(test)
a_windows_path_is_cut_before_its_last_name :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	gtx := ui.Ctx {
		shaper    = r.h.p.shaper,
		allocator = context.temp_allocator,
	}
	path := `C:\Users\someone\Documents\projects\leita\build\node_modules`
	cut := cut_path(&gtx, path, 220, `\/`)
	testing.expect(t, cut != path, "the path is cut")
	testing.expect(t, strings.has_suffix(cut, `\node_modules`), cut)
	testing.expect(t, strings.contains(cut, "…"), cut)
	testing.expect(t, strings.has_prefix(cut, `C:\`), cut)
	// Wide enough, it is whole.
	testing.expect_value(t, cut_path(&gtx, path, 4000, `\/`), path)
}

// groups_with_recent is the host's answer with a Build output group holding one
// folder in use (touched in the last week) and one that is not, beside the Trash.
@(private = "file")
groups_with_recent :: proc(r: ^Reclaim_Rig) {
	build := make([]query.Candidate, 2, context.temp_allocator)
	build[0] = {node = 11, path = "/top/a/target", bytes = 20_000_000_000, modified = 1}
	build[1] = {node = 12, path = "/top/b/.next", bytes = 3_000_000_000, recent = true}
	trash := make([]query.Candidate, 1, context.temp_allocator)
	trash[0] = {node = 31, path = "/trash", bytes = 3_000_000_000}
	groups := make([]query.Reclaim_Group, 2, context.temp_allocator)
	groups[0] = {name = "Trash", reason = "Deleted.", trash = true, items = trash, bytes = 3_000_000_000}
	groups[1] = {name = "Build output", reason = "Rebuilt.", items = build, bytes = 23_000_000_000}
	ui.probe_deliver(
		&r.h.p,
		query.Reclaim{generation = 1, dir = query.ROOT},
		query.Reclaim_Result{generation = 1, ready = true, groups = groups, bytes = 26_000_000_000},
	)
	ui.probe_advance(&r.h.p, 10, 1.0 / 60)
}

// A group's box is a dash while some of its folders are chosen and some not, and
// the screen reader is told so. Clicking it never chooses a folder that is
// likely in use: that is the one delete that costs something.
@(test)
a_group_box_is_mixed_and_never_chooses_what_is_in_use :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	groups_with_recent(&r)

	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, "All Build output") && strings.contains(said, "mixed"), said)

	in_use := query.Candidate{node = 12, recent = true}
	idle := query.Candidate{node = 11}
	// At first the idle folder is chosen and the one in use is not: mixed. A click
	// finds every idle folder chosen, so it clears the group.
	testing.expect(t, ui.probe_click(p, "All Build output"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !is_chosen(&r.m, idle), "the first click clears the idle folder")
	testing.expect(t, !is_chosen(&r.m, in_use), "and the one in use stays unchosen")
	// The next one chooses the idle folders again, and still not the one in use.
	testing.expect(t, ui.probe_click(p, "All Build output"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, is_chosen(&r.m, idle), "the second click chooses the idle folder")
	testing.expect(t, !is_chosen(&r.m, in_use), "and the one in use stays unchosen")
	said = ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, "mixed"), "mixed again")

	// Only a person's own click on the folder chooses it, and then the group is all.
	testing.expect(t, ui.probe_click(p, "/top/b/.next"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, is_chosen(&r.m, in_use))
	said = ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, !strings.contains(said, "mixed"), "all chosen is not mixed")
}

// Every size of Reclaim ends on one edge: the Trash's, each group's total and each
// folder's.
@(test)
reclaim_sizes_share_a_right_edge :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	groups_with_recent(&r)

	edge :: proc(t: ^testing.T, p: ^ui.Probe, name: string) -> f32 {
		b := ui.probe_bounds(p, name)
		testing.expectf(t, b.w > 0, "%q is drawn", name)
		return b.x + b.w
	}
	trash := edge(t, p, "3.0 GB")
	total := edge(t, p, "23.0 GB")
	folder := edge(t, p, "20.0 GB")
	testing.expectf(t, abs(trash - total) < 0.5, "trash %v, group %v", trash, total)
	testing.expectf(t, abs(folder - total) < 0.5, "folder %v, group %v", folder, total)
	// And the button that empties the Trash ends there too.
	empty := ui.probe_bounds(p, "Empty Trash")
	testing.expectf(t, abs(empty.x + empty.w - total) < 0.5, "button ends at %v", empty.x + empty.w)
}

// Empty Trash and Clean up are the same size, each with the Trash icon.
@(test)
empty_trash_and_clean_up_are_alike :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	groups_with_recent(&r)

	empty, clean := ui.probe_bounds(p, "Empty Trash"), ui.probe_bounds(p, "Clean up")
	testing.expectf(t, empty.h > 0 && abs(empty.h - clean.h) < 0.5, "%v tall and %v", empty.h, clean.h)
}

// The header says how much can be reclaimed, with the caveat behind an icon, and
// the waiting text speaks of the scan only while one runs.
@(test)
reclaim_says_what_it_waits_for_only_while_scanning :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	groups_with_recent(&r)
	testing.expect(t, ui.probe_tagged(p, "26.0 GB charged"), "the header gives the charged share")
	testing.expect(t, !ui.probe_tagged(p, "Reclaim looks once the scan is done."))
	testing.expect(t, ui.probe_tagged(p, "About charged share"), "the caveat has its icon")

	// A scan under way: Reclaim waits for it, and says so.
	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result{generation = 2, state = .Scanning, target = "/top"},
	)
	ui.probe_deliver(
		p,
		query.Reclaim{generation = 2, dir = query.ROOT},
		query.Reclaim_Result{generation = 2},
	)
	r.m.generation = 2
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Reclaim looks once the scan is done."), "scanning")

	// The scan over and Reclaim not yet answered: the scan is not what it waits for.
	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result{generation = 2, state = .Done, target = "/top"},
	)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, "Reclaim looks once the scan is done."), "done")
}

// The Clean up confirmation leads with its warning, and gives each folder's size
// beside its path.
@(test)
clean_up_confirmation_leads_with_the_warning_and_sizes_each_path :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	groups_with_recent(&r)

	testing.expect(t, ui.probe_click(p, "Clean up"))
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, r.m.clean_open)
	testing.expect(t, ui.probe_tagged(p, "Deleted permanently, not moved to the Trash. Each comes back when it is next built, installed or run."))
	path, _ := last_tag(p, "/top/a/target")
	size, _ := last_tag(p, "20.0 GB")
	testing.expect(t, path.h > 0 && size.h > 0, "a path and its size")
	testing.expect(t, size.x > path.x + path.w, "the size is beside the path, not under it")
	testing.expectf(t, abs((path.y + path.h / 2) - (size.y + size.h / 2)) < 4, "on one line: %v and %v", path, size)
}

// A click that opens a confirmation leaves the pointer on the button it pressed;
// the scrim, which is over it, takes the hover.
@(test)
a_button_pressed_to_open_a_dialog_is_not_hovered_under_its_scrim :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	groups_with_recent(&r)

	button, _ := ui.probe_find(p, "Clean up")
	testing.expect(t, ui.probe_click(p, "Clean up"))
	ui.probe_advance(p, 30, 1.0 / 60)
	testing.expect(t, r.m.clean_open)
	testing.expect(t, p.router.hover != button.area, "Clean up is not hovered under the dialog")
}

// folders_cut is the host's answer with one folder whose path is too long for its
// row and one that fits.
@(private = "file")
folders_cut :: proc(r: ^Reclaim_Rig) {
	items := make([]query.Candidate, 2, context.temp_allocator)
	items[0] = {node = 21, path = "/top/a/node_modules", bytes = 4096}
	items[1] = {node = 22, path = LONG_PATH, bytes = 4096}
	groups := make([]query.Reclaim_Group, 1, context.temp_allocator)
	groups[0] = {name = "Dependencies", reason = WHY, items = items, bytes = 8192}
	ui.probe_deliver(
		&r.h.p,
		query.Reclaim{generation = 1, dir = query.ROOT},
		query.Reclaim_Result{generation = 1, ready = true, groups = groups, bytes = 8192},
	)
	ui.probe_advance(&r.h.p, 10, 1.0 / 60)
}

@(private = "file")
LONG_PATH :: "/top/some/very/deep/nested/project/with/a/long/path/name/inside/another/folder/node_modules"

@(private = "file")
WHY :: "Installed again from the project's manifest by its package manager."

// Reclaim says nothing in a sentence above or among its folders: why a group is
// safe is behind its info icon, so no paragraph can wrap and push them down.
@(test)
reclaim_has_no_prose_among_its_folders :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	folders_cut(&r)
	testing.expect(t, !ui.probe_tagged(p, WHY), "the reason is not drawn")
	testing.expect(t, ui.probe_bounds(p, "About Dependencies").w > 0, "it is behind the group's icon")
	first := ui.probe_bounds(p, "/top/a/node_modules")
	head := ui.probe_bounds(p, "All Dependencies")
	testing.expect(t, first.y - head.y < 60, "the first folder follows its header at once")
}

// A path cut to its row shows the whole in a tooltip, and a reader hears the
// whole as its name; a path that fits gets neither.
@(test)
a_cut_path_says_the_whole_on_hover :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	folders_cut(&r)

	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, `checkbox "`+LONG_PATH+`"`), said)
	cut := ui.probe_bounds(p, LONG_PATH)
	testing.expect(t, cut.w > 0, "the cut folder is drawn")
	ui.probe_move(p, cut.x + cut.w / 2, cut.y + cut.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	tips := 0
	for n in ui.probe_current(p).nodes {
		if n.semantics.role == .Tooltip && n.semantics.label == LONG_PATH {
			tips += 1
		}
	}
	testing.expect_value(t, tips, 1)

	fit := ui.probe_bounds(p, "/top/a/node_modules")
	testing.expect(t, fit.w > 0, "the short folder is drawn whole")
	ui.probe_move(p, fit.x + fit.w / 2, fit.y + fit.h / 2)
	ui.probe_advance(p, 30, 1.0 / 60)
	for n in ui.probe_current(p).nodes {
		testing.expect(t, n.semantics.role != .Tooltip || n.semantics.label != "/top/a/node_modules", "a whole path has no tooltip")
	}
}

// Each group says what it is in plain words under its name, and the Reclaim tab
// says in a tooltip that it is where space is freed.
@(test)
a_group_is_said_plainly_under_its_name_and_the_tab_says_what_it_is_for :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)

	p := &r.h.p
	said := ui.probe_semantics(p, context.temp_allocator)
	testing.expect(t, strings.contains(said, "Rebuilds itself from the project"), said)
	testing.expect(t, ui.probe_tagged(p, "Files you already deleted"), "the Trash's caption")
	testing.expect(t, ui.probe_tagged(p, "All Dependencies"), "the name stays")

	at, _ := ui.probe_center(p, "Reclaim")
	ui.probe_move(p, at.x, at.y)
	ui.probe_advance(p, 12, 1.0 / 60)
	heard := false
	for tag in ui.probe_current(p).tags {
		heard ||= tag.name == "Free up space"
	}
	testing.expect(t, heard, "hovering the tab says Free up space")
}

// Clean up, at the foot of Reclaim, keeps the window's margin above the status bar.
@(test)
clean_up_keeps_the_margin_above_the_status_bar :: proc(t: ^testing.T) {
	r: Reclaim_Rig
	reclaim_open(&r)
	defer reclaim_close(&r)
	p := &r.h.p
	clean := ui.probe_bounds(p, "Clean up")
	testing.expect(t, clean.h > 0, "Clean up is drawn")
	gap := (p.size.y - TOOL) - (clean.y + clean.h)
	testing.expectf(t, abs(gap - PAD) < 0.5, "Clean up ends %v above the status bar, not %v", gap, PAD)
}
