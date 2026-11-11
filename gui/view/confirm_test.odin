package leita_view

import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../command"
import "../query"

@(private = "file")
Confirm_Rig :: struct {
	m: Model,
	h: render.Headless,
}

@(private = "file")
confirm_open :: proc(r: ^Confirm_Rig) {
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
confirm_close :: proc(r: ^Confirm_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

// The Trash question names the entry and, under it, where it is and what it
// holds, since two entries share a name.
@(test)
the_trash_question_gives_the_path_and_size :: proc(t: ^testing.T) {
	r: Confirm_Rig
	confirm_open(&r)
	defer confirm_close(&r)

	p := &r.h.p

	aim(
		&r.m,
		{
			node = 5,
			name = "node_modules",
			directory = true,
			path = "/top/web/node_modules",
			bytes = 1_800_000_000,
		},
	)
	r.m.trash_open = true
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Trash node_modules?"), "the title")
	testing.expect(t, ui.probe_tagged(p, "/top/web/node_modules"), "the whole path")
	testing.expect(t, ui.probe_tagged(p, "1.8 GB"), "and what it holds")
	testing.expect(
		t,
		ui.probe_tagged(
			p,
			"node_modules and everything in it will be moved to the Trash, where it can be restored. It still uses disk space until the Trash is emptied.",
		),
		"the body says the space is not freed until the Trash is emptied",
	)

	testing.expect(t, ui.probe_click_top(p, "Move to Trash"), "the button says what it does")
	trashed, sent_it := sent(p, command.Trash).?
	testing.expect(t, sent_it, "it asks the host")
	testing.expect_value(t, trashed.entry.node, 5)
	testing.expect(t, !r.m.trash_open)
}

// A path too long for the question is cut at the size it is drawn in, so it
// reaches the room it has, and a reader hears the whole of it.
@(test)
a_long_path_in_the_trash_question_is_cut_to_its_room_and_heard_whole :: proc(t: ^testing.T) {
	r: Confirm_Rig
	confirm_open(&r)
	defer confirm_close(&r)

	p := &r.h.p
	path := "/top/projects/clients/acme/website/node_modules/.cache/babel-loader/production/stale"
	aim(&r.m, {node = 5, name = "stale", directory = true, path = path, bytes = 1_800_000_000})
	r.m.trash_open = true
	ui.probe_advance(p, 10, 1.0 / 60)

	cut := ""
	for n in ui.probe_names(p) {
		if len(n) < len(path) && strings.has_prefix(n, "/top") && strings.has_suffix(n, "stale") {
			cut = n
		}
	}
	testing.expect(t, cut != "", "the path is cut")
	room := ui.probe_bounds(p, cut)
	testing.expectf(t, room.w <= TRASH_ROOM, "it fits its room: %v of %v", room.w, TRASH_ROOM)
	testing.expectf(t, room.w > TRASH_ROOM - 20, "and leaves no slack: %v of %v", room.w, TRASH_ROOM)
	heard := false
	for n in ui.probe_current(p).nodes {
		heard ||= n.semantics.role == .Text && n.semantics.label == path
	}
	testing.expect(t, heard, "a reader hears the whole path")
}

// Rename needs a name that is not empty and not the one it has: the dialog says
// which is wrong, and the button cannot be pressed.
@(test)
rename_refuses_an_empty_or_unchanged_name_and_says_why :: proc(t: ^testing.T) {
	r: Confirm_Rig
	confirm_open(&r)
	defer confirm_close(&r)

	p := &r.h.p

	aim(&r.m, {node = 5, name = "docs", directory = true, path = "/top/web/docs", bytes = 1})
	begin_rename(&r.m)
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "/top/web"), "the folder is the subtitle")
	// Opened on the name it has, the dialog does not say so before it is touched,
	// and the button is out of reach all the same.
	testing.expect(t, !ui.probe_tagged(p, "That is already its name."), "quiet on open")
	ui.probe_click_top(p, "Rename")
	testing.expect(t, sent(p, command.Rename) == nil, "nothing is sent for the name it has")

	ui.text_set(&r.m.rename, "docs2")
	ui.probe_advance(p, 10, 1.0 / 60)
	ui.text_set(&r.m.rename, "docs")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "That is already its name."), "the same name, once edited")
	ui.probe_click_top(p, "Rename")
	testing.expect(t, sent(p, command.Rename) == nil, "nothing is sent for the same name")
	testing.expect(t, r.m.rename_open, "and the dialog stays")

	ui.text_set(&r.m.rename, "")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Enter a name."), "an empty name")
	ui.probe_key(p, .Enter)
	testing.expect(t, sent(p, command.Rename) == nil, "Enter sends nothing for an empty name")
	testing.expect(t, r.m.rename_open, "and the dialog stays")

	ui.text_set(&r.m.rename, "pages")
	ui.probe_advance(p, 10, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(p, "Enter a name."), "no reason left")
	testing.expect(t, ui.probe_click_top(p, "Rename"))
	renamed, sent_it := sent(p, command.Rename).?
	testing.expect(t, sent_it, "a new name is sent")
	testing.expect_value(t, command.text_of(&renamed.name), "pages")
	testing.expect_value(t, renamed.entry.node, 5)
}

// The toast for an entry moved to the Trash offers Show in Trash, which asks the
// host to open the Trash: the host has no restore of its own to offer as Undo.
@(test)
the_trashed_toast_offers_show_in_trash :: proc(t: ^testing.T) {
	r: Confirm_Rig
	confirm_open(&r)
	defer confirm_close(&r)

	p := &r.h.p

	ui.probe_deliver(
		p,
		query.Progress{},
		query.Progress_Result {
			generation = 1,
			state = .Done,
			target = "/top",
			notice = {id = 1, trashed = true, text = "Moved docs to the Trash"},
		},
	)
	ui.probe_advance(p, 20, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(p, "Moved docs to the Trash"), "the toast")
	testing.expect(t, ui.probe_click(p, "Show in Trash"), "its action")
	_, asked := sent(p, command.Show_Trash).?
	testing.expect(t, asked, "opens the Trash")
	testing.expect(t, sent(p, command.Reveal) == nil, "and shows no saved file")
}
