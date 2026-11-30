//review:ignore history-coupled-file location.odin already preserves raw path edits; only menu targets and rename prefill change here.
package leita_view

import "core:strings"

import "jm:ui"
import "jm:ui/design"
import "jm:ui/ops"
import "jm:ui/primer"

import "../../human"
import "../command"
import "../query"

/*
Where the window has been, and what it can do to an entry.

Every directory opened is remembered, so the mouse's back and forward buttons, or
Alt with an arrow, walk the way back and forth as a browser does. A right click on
an arc offers what can be done to its entry: open it, show it in the file manager,
rename it, move it to the Trash. The view only asks; the host does it and says how
it went in a notice.
*/

// HISTORY is how many directories back the window remembers.
HISTORY :: 256

// Menu_From is where the right-click menu was opened, which is where it is drawn.
Menu_From :: enum u8 {
	Sunburst,
	Treemap,
	Icicle,
	Contents,
	Largest,
	Search,
}

// Target is the entry a menu or dialog is about, kept past the frame it was
// chosen in because the rings it came from are replaced every tick.
Target :: struct {
	node:      u32,
	name:      string, // owned
	directory: bool,
	hub:       bool, // the directory at the centre, not an arc
	path:      string, // owned; whole, "" when the view does not know it
	bytes:     u64,
}

// open makes dir the one shown, in the sunburst and the listing both, and
// remembers the one it replaces. A search gives way to it.
open :: proc(m: ^Model, dir: u32) {
	if m.searching {
		close_search(m)
	}
	if dir == m.dir {
		return
	}
	if len(m.back) == HISTORY {
		ordered_remove(&m.back, 0)
	}
	append(&m.back, m.dir)
	clear(&m.forward)
	m.dir = dir
	m.scroll = {}
}

go_back :: proc(m: ^Model) {
	if dir, ok := pop_safe(&m.back); ok {
		append(&m.forward, m.dir)
		m.dir = dir
		m.scroll = {}
	}
}

go_forward :: proc(m: ^Model) {
	if dir, ok := pop_safe(&m.forward); ok {
		append(&m.back, m.dir)
		m.dir = dir
		m.scroll = {}
	}
}

// forget_history drops the way back and forth, for a new scan whose tree numbers
// its nodes afresh.
forget_history :: proc(m: ^Model) {
	clear(&m.back)
	clear(&m.forward)
}

// leave_gone moves the window off the directory it shows, which the host has
// forgotten (moved to the Trash, or cleaned up), to up, the nearest ancestor still
// in the tree, and drops the directory from the history. The host forgets a node
// without telling the window, so a history id is found out when it is reached;
// until then it is only a number that names nothing, never drawn.
@(private)
leave_gone :: proc(m: ^Model, up: u32) {
	gone := m.dir
	m.dir = up
	m.scroll = {}
	drop_id :: proc(ids: ^[dynamic]u32, gone, here: u32) {
		kept := 0
		for id in ids^ {
			if id != gone {
				ids[kept] = id
				kept += 1
			}
		}
		resize(ids, kept)
		// A step to the place already shown goes nowhere.
		for len(ids) > 0 && ids[len(ids) - 1] == here {
			pop(ids)
		}
	}
	drop_id(&m.back, gone, up)
	drop_id(&m.forward, gone, up)
}

// walk_history walks the history on the mouse's back and forward buttons, or Alt with
// an arrow, wherever the pointer is: keys the frame asks for window-wide. The
// platform's command key, Cmd on macOS and Ctrl elsewhere, with L edits the
// location, with F searches, and with R scans the place again; F10 opens the Menu. None of them
// acts while a modal dialog is open: the window behind it is not the person's
// to change, and a field opened there would take the keyboard out of the dialog.
@(private)
walk_history :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	nav := ui.claim_id(gtx)
	ui.key_interest(gtx, nav, .Browser_Back)
	ui.key_interest(gtx, nav, .Browser_Forward)
	ui.key_interest(gtx, nav, .Left, {.Alt})
	ui.key_interest(gtx, nav, .Right, {.Alt})
	ui.key_interest(gtx, nav, .L, {ui.SHORTCUT})
	ui.key_interest(gtx, nav, .F, {ui.SHORTCUT})
	ui.key_interest(gtx, nav, .R, {ui.SHORTCUT})
	ui.key_interest(gtx, nav, .F10)
	for e in ui.events(gtx, nav) {
		if e.kind != .Key || dialog_open(m) {
			continue
		}
		#partial switch e.key {
		case .Browser_Back, .Left:
			go_back(m)
		case .Browser_Forward, .Right:
			go_forward(m)
		case .L:
			if len(m.trail) > 0 {
				close_search(m)
				edit_location(m, crumb_path(gtx, m.trail[:]))
			}
		case .F:
			open_search(m)
		case .R:
			rescan(gtx, prog)
		case .F10:
			m.settings_open = true
		}
	}
}

// dialog_open is whether a modal dialog is over the window.
@(private)
dialog_open :: proc(m: ^Model) -> bool {
	return(
		m.status_open || m.about_open || m.updates_open ||
		m.notices_open ||
		m.licence_open ||
		m.record_open ||
		m.monitor_open ||
		m.export_open ||
		m.rename_open ||
		m.trash_open ||
		m.clean_open ||
		m.empty_open \
	)
}

// can_rescan is whether there is a finished scan to run again: a place, and no
// scan running there.
@(private)
can_rescan :: proc(prog: ^query.Progress_Result) -> bool {
	return prog != nil && prog.target != "" && prog.state != .Scanning
}

// rescan scans the place again, which picks up what changed on disk since;
// nothing while a scan runs or before one.
@(private)
rescan :: proc(gtx: ^ui.Ctx, prog: ^query.Progress_Result) {
	if !can_rescan(prog) {
		return
	}
	ui.command(gtx, command.Command(command.Scan{path = command.text_make(prog.target)}))
}

// aim keeps the real name for editing. Menus and dialog prose make it safe
// when drawn; accepting the unedited name never sends a rename.
@(private)
aim :: proc(m: ^Model, t: Target) {
	delete(m.target.name)
	delete(m.target.path)
	m.target = t
	m.target.name = strings.clone(t.name)
	m.target.path = strings.clone(t.path)
}

@(private)
entry_of :: proc(m: ^Model) -> command.Entry {
	return {generation = m.generation, node = m.target.node}
}

// open_file asks the host to open the file node as the system would, in the
// application it opens it with. The menu's Open is the other kind: a directory
// made the one shown.
@(private)
open_file :: proc(gtx: ^ui.Ctx, m: ^Model, node: u32) {
	ui.command(
		gtx,
		command.Command(command.Open{entry = {generation = m.generation, node = node}}),
	)
}

// entry_menu is the right-click menu, under anchor moved by at: the point
// clicked in the sunburst, or a list row's name with at zero. The caller draws it
// in the anchor's own space.
@(private)
entry_menu :: proc(gtx: ^ui.Ctx, m: ^Model, anchor: ui.Last_Widget, at := ops.Point{}) {
	ops.transform_push(gtx.scene, ops.translate(at.x, at.y))
	defer ops.transform_pop(gtx.scene)
	menu := primer.action_menu_open(
		gtx,
		&m.menu_open,
		anchor,
		name = trf(gtx, .Actions_For, safe(gtx, m.target.name)),
	)
	defer primer.action_menu_close(&menu)
	if !menu.visible {
		return
	}
	t := m.target
	if t.directory &&
	   !t.hub &&
	   primer.action_menu_item(&menu, tr(.Open), leading = .File_Directory_Open_Fill) {
		open(m, t.node)
	}
	if !t.directory && primer.action_menu_item(&menu, tr(.Open_File), leading = .File) {
		open_file(gtx, m, t.node)
	}
	if primer.action_menu_item(&menu, tr(.Locate), leading = .File_Directory_Symlink) {
		ui.command(gtx, command.Command(command.Locate{entry = entry_of(m)}))
	}
	if t.path != "" && primer.action_menu_item(&menu, tr(.Copy_Path), leading = .Copy) {
		ui.clipboard_write(gtx, t.path)
		m.menu_open = false
	}
	if t.hub {
		return
	}
	if primer.action_menu_item(&menu, tr(.Rename), leading = .Pencil) {
		begin_rename(m)
	}
	primer.action_menu_divider(&menu)
	if primer.action_menu_item(&menu, tr(.Trash), leading = .Trash, variant = .Danger) {
		m.trash_open = true
	}
}

// begin_rename opens the Rename dialog for the target, its name selected.
@(private)
begin_rename :: proc(m: ^Model) {
	ui.text_set(&m.rename, m.target.name)
	ui.text_select(&m.rename, 0, len(m.target.name))
	m.rename_open, m.rename_focus, m.rename_edited = true, true, false
}

// Item_Action is what a key on a focused item asks of it, the keyboard's
// route to the entry menu's choices.
@(private)
Item_Action :: enum u8 {
	None,
	Menu, // Shift+F10 or the Menu key: the entry menu, anchored to the item
	Trash, // Delete: the Move-to-Trash question
	Rename, // F2: the Rename dialog
}

// item_action is the action Key event e asks of the item that has focus.
@(private)
item_action :: proc(e: ui.Event) -> Item_Action {
	if e.kind != .Key {
		return .None
	}
	switch {
	case e.key == .Menu && e.mods == {}, e.key == .F10 && e.mods == {.Shift}:
		return .Menu
	case e.key == .Delete && e.mods == {}:
		return .Trash
	case e.key == .F2 && e.mods == {}:
		return .Rename
	}
	return .None
}

// handle_item_key does what key event e asks of the focused item t, as the right-click
// menu's choices would: aim at it, then open its menu (drawn from from, at
// the point at in its anchor) or the question. A hub can only be asked about in
// the menu. It reports whether e was one of those keys.
@(private)
handle_item_key :: proc(
	m: ^Model,
	e: ui.Event,
	from: Menu_From,
	t: Target,
	at := ops.Point{},
) -> bool {
	act := item_action(e)
	if act == .None || (t.hub && act != .Menu) {
		return false
	}
	aim(m, t)
	switch act {
	case .Menu:
		m.menu_from, m.menu_at, m.menu_open = from, at, true
	case .Trash:
		m.trash_open = true
	case .Rename:
		begin_rename(m)
	case .None:
	}
	return true
}

// row_menu gives a list row's name button the right-click menu: a right press on it aims the menu at t and opens it there,
// and while it is open for t from this list it is drawn under the button. A
// button acts on left clicks only, so a right press reaches its area unclaimed.
// The same row, focused, takes Shift+F10 and the Menu key for the menu, Delete
// for the Trash and F2 for Rename.
@(private)
row_menu :: proc(gtx: ^ui.Ctx, m: ^Model, from: Menu_From, name: ui.Last_Widget, t: Target) {
	for e in ui.events(gtx, name.id) {
		if e.kind == .Press && e.button == .Right {
			aim(m, t)
			m.menu_from, m.menu_open = from, true
		}
		handle_item_key(m, e, from, t)
	}
	if m.menu_open && m.menu_from == from && m.target.node == t.node && !m.target.hub {
		entry_menu(gtx, m, name)
	}
}

// dialogs are the questions a menu choice asks before it becomes a command.
@(private)
dialogs :: proc(gtx: ^ui.Ctx, m: ^Model) {
	trash_dialog(gtx, m)

	cancel, rename := false, false
	buttons := [2]primer.Dialog_Button {
		{content = tr(.Cancel), clicked = &cancel},
		{content = tr(.Rename), type = .Primary, clicked = &rename},
	}
	// Rename needs a name that is not the one it has: say which it lacks beside
	// the field, and leave the button out of reach until it has it.
	typed := ui.text_string(&m.rename)
	reason := rename_reason(typed, m.target.name)
	buttons[1].disabled = reason != .None
	m.rename_edited ||= typed != m.target.name
	if primer.dialog(
		gtx,
		&m.rename_open,
		tr(.Rename),
		cut_path(gtx, safe(gtx, parent_of(m.target.path, m.target.name)), RENAME_ROOM),
		footer = buttons[:],
		width = .Medium,
		narrow = .Fullscreen,
	) {
		ui.column(gtx, gap = 8, align = .Fill)
		field := primer.text_input(gtx, &m.rename, block = true, name = tr(.New_Name))
		// The name is what the dialog is for, so typing goes straight into it. The
		// menu that opened the dialog hands focus back to the sunburst a frame after
		// it closes, so this asks until the field has it.
		if m.rename_focus {
			if ui.focused(gtx) == field.id {
				m.rename_focus = false
			} else {
				ui.focus_request(gtx, field.id)
			}
		}
		// The reason keeps its line, so the dialog does not move as it comes and goes.
		// Opened on the name it has, the dialog does not tell it so before it is touched.
		primer.text(
			gtx,
			rename_reason_text(reason) if m.rename_edited else "",
			.Small,
			color = primer.color(.Fg_Color_Muted),
		)
		rename &&= reason == .None
		rename ||= field.submitted && reason == .None
	}
	if cancel {
		m.rename_open = false
	}
	if rename {
		m.rename_open = false
		name := ui.text_string(&m.rename)
		if rename_reason(name, m.target.name) == .None {
			ui.command(
				gtx,
				command.Command(
					command.Rename{entry = entry_of(m), name = command.text_make(name)},
				),
			)
		}
	}
}

// TRASH_TOAST marks a toast kept in saved_toasts as the one for an entry moved to
// the Trash, whose action opens the Trash, where the others' show a saved file.
// Notice ids count up from 1 and never reach it.
@(private)
TRASH_TOAST :: u32(1) << 31

// path_line draws path muted and small, cut to room measured at that size. Its
// whole is what a reader hears, and what the pointer sees in a tooltip when it is
// cut.
@(private)
path_line :: proc(gtx: ^ui.Ctx, path: string, room: f32) {
	shown := safe(gtx, path)
	label := cut_path(gtx, shown, room, size = .Small)
	if ui.stack(gtx) {
		p := ui.widget_open(gtx)
		st := primer.text_style(.Small)
		t := design.shape_style(gtx, label, st, primer.font_for(gtx, st.weight))
		sz := ui.constrain(gtx.constraints, {t.width, t.height})
		design.draw_text(gtx, t, {0, 0}, primer.color(.Fg_Color_Muted))
		ops.tag(gtx.scene, p.id, label, {0, 0, sz.x, sz.y})
		ui.semantics(gtx, &p, {role = .Text, label = shown})
		ui.widget_close(gtx, &p, {size = sz})

		if label != shown {
			primer.tooltip(gtx, raw_tip_text(gtx, path), ui.last_widget(gtx))
		}
	}
}

// TRASH_ROOM is the width a path has in the Trash confirmation: a Medium dialog's
// 320px, less the padding of its body and the size beside the path.
@(private)
TRASH_ROOM :: f32(320 - 2 * 16 - 12) - SIZE_WIDTH

// RENAME_ROOM is the width the folder has under Rename's title, short of its
// close button.
@(private)
RENAME_ROOM :: f32(240)

// Rename_Reason is why a name typed into the Rename dialog cannot be used.
@(private)
Rename_Reason :: enum u8 {
	None,
	Empty,
	Same,
}

// rename_reason is why typed cannot rename an entry called was: it is empty, or
// is the name it has.
@(private)
rename_reason :: proc(typed, was: string) -> Rename_Reason {
	switch {
	case typed == "":
		return .Empty
	case typed == was:
		return .Same
	}
	return .None
}

// rename_reason_text says r in words, "" for none.
@(private)
rename_reason_text :: proc(r: Rename_Reason) -> string {
	switch r {
	case .None:
		return ""
	case .Empty:
		return tr(.Rename_Empty)
	case .Same:
		return tr(.Rename_Same)
	}
	return ""
}

// parent_of is the folder holding the entry called name at path, or name when the
// path is not known or does not end in it.
@(private)
parent_of :: proc(path, name: string) -> string {
	if strings.has_suffix(path, name) && len(path) > len(name) {
		parent := path[:len(path) - len(name)]
		if len(parent) > 1 {
			parent = strings.trim_right(parent, SEPARATORS)
		}
		return parent
	}
	return name
}

// trash_dialog asks before an entry is moved to the Trash, naming it and, under
// the question, where it is and what it holds, since two entries share a name.
@(private)
trash_dialog :: proc(gtx: ^ui.Ctx, m: ^Model) {
	cancel, confirm := false, false
	buttons := [2]primer.Dialog_Button {
		{content = tr(.Cancel), auto_focus = true, clicked = &cancel},
		{content = tr(.Trash), type = .Danger, clicked = &confirm},
	}
	if primer.dialog(
		gtx,
		&m.trash_open,
		trf(gtx, .Trash_Title, safe(gtx, m.target.name)),
		footer = buttons[:],
		width = .Medium,
		narrow = .Fullscreen,
	) {
		ui.column(gtx, gap = 4, align = .Fill)
		primer.text(gtx, trf(gtx, .Trash_Body, safe(gtx, m.target.name)))
		if m.target.path != "" {
			ui.spacer(gtx, 4)
			if ui.row(gtx, gap = 12, align = .Center) {
				ui.flexible(gtx, 1)
				path_line(gtx, m.target.path, TRASH_ROOM)
				size_cell(gtx, human.bytes(m.target.bytes), color = primer.color(.Fg_Color_Muted))
			}
		}
	}
	if cancel {
		m.trash_open = false
	}
	if confirm {
		m.trash_open = false
		ui.command(gtx, command.Command(command.Trash{entry = entry_of(m)}))
	}
}

// notice floats what came of each request in a toast at the window's lower left,
// clear of the actions at the foot of the panels, such as Reclaim's Clean up. One
// that went well leaves on its own; one that failed stays until dismissed. One
// that saved a file offers Locate, which shows it in the file manager.
@(private)
notice :: proc(gtx: ^ui.Ctx, m: ^Model, n: query.Notice) {
	if n.id != 0 && n.id != m.notice_seen {
		m.notice_seen = n.id
		opts: primer.Toast_Options
		switch {
		case n.saved:
			opts.action = tr(.Locate)
		case n.trashed:
			opts.action = tr(.Show_In_Trash)
		}
		toast := primer.toast_push(
			&m.toasts,
			safe(gtx, n.text),
			.Error if n.failed else .Success,
			opts,
		)
		if n.saved {
			m.saved_toasts[toast] = n.id
		} else if n.trashed {
			m.saved_toasts[toast] = n.id | TRASH_TOAST
		}
	}
	// Keep the floating notices above the fixed status bar.
	height := gtx.viewport.y
	gtx.viewport.y = max(0, height - TOOL)
	ev := primer.toaster(gtx, &m.toasts, .Bottom_Start)
	gtx.viewport.y = height
	if ev.dismissed != 0 && ev.dismissed == m.renewal_toast {
		m.renewal_seen = true
	}
	if ev.dismissed != 0 && ev.dismissed == m.trial_toast {
		m.trial_seen = true
		ui.command(gtx, command.Command(command.Dismiss_Trial{}))
	}
	if ev.action != 0 && ev.action == m.trial_toast {
		// Primer dismisses action toasts by default. Opening Licence keeps this
		// persistent notice in place, with its original enter animation finished.
		for &toast in m.toasts.items {
			if toast.id == ev.action {
				toast.leaving = false
			}
		}
		licence_show(m)
	}
	if notice, ok := m.saved_toasts[ev.action]; ok && ev.action != 0 {
		if notice & TRASH_TOAST != 0 {
			ui.command(gtx, command.Command(command.Show_Trash{}))
		} else {
			ui.command(gtx, command.Command(command.Reveal{notice = notice}))
		}
	}
	// A toast gone, timed out or dismissed, has no Locate to press.
	gone := make([dynamic]int, gtx.allocator)
	for toast in m.saved_toasts {
		showing := false
		for t in m.toasts.items {
			showing ||= t.id == toast && !t.leaving
		}
		if !showing {
			append(&gone, toast)
		}
	}
	for toast in gone {
		delete_key(&m.saved_toasts, toast)
	}
}

// LEITA_LINK is the only text the product-link offer copies.
LEITA_LINK :: "https://mordaunt.dev/leita/"

// note_recommend opens the product-link offer for a notice that earned it,
// until it is dismissed. A fresh install has not dismissed it. A previous run
// that was already offered loads recommend_dismissed from settings. A later
// partial or failed notice takes the offer off the screen, so it is not left
// asking beside a failure. The once-per-install flag is unchanged.
@(private)
note_recommend :: proc(m: ^Model, prog: ^query.Progress_Result) {
	if prog == nil || prog.notice.id == 0 {
		return
	}
	if prog.notice.failed {
		m.recommend_open = false
		return
	}
	if m.recommend_dismissed || !prog.notice.recommend {
		return
	}
	if m.recommend_notice != prog.notice.id {
		m.recommend_notice = prog.notice.id
		m.recommend_open = true
	}
}

// recommend_offer is the one product link, under the toolbar, clear of the
// result toast and of Show in Trash. The line says what the button is for.
// Copy writes the link and nothing else.
@(private)
recommend_offer :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if !m.recommend_open {
		return
	}
	if ui.inset(gtx, {right = PAD}) {
		if ui.row(gtx, gap = 8, align = .Center) {
			primer.text(
				gtx,
				tr(.Recommend_Ask),
				.Small,
				color = primer.color(.Fg_Color_Muted),
			)
			if primer.button(gtx, tr(.Recommend_Copy), .Default, size = .Small) {
				ui.clipboard_write(gtx, LEITA_LINK)
			}
			ui.flexible(gtx, 1)
			if primer.icon_button(
				gtx,
				.X_Circle_Fill,
				tr(.Recommend_Dismiss),
				.Invisible,
				size = .Small,
			) {
				m.recommend_open = false
				m.recommend_dismissed = true
				ui.command(gtx, command.Command(command.Dismiss_Recommend{}))
			}
		}
	}
}
