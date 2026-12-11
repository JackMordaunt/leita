/*
Package view is leita's window, drawn in Primer: a frame of plain data that needs
what it shows and sends what the user asks for. It imports the contract (query,
command) and jm:ui, and nothing of the scan, so a test drives it with a ui.Probe
and shapes of its own making.

Nothing here waits. Every need is answered as soon as the host has anything, and
again each time the scan moves on, so a directory's listing appears, grows and
reorders while the reader is still inside it.
*/
package leita_view

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

import "jm:i18n"
import "jm:ui"
import "jm:ui/design"
import "jm:ui/ops"
import "jm:ui/primer"
import tok "jm:ui/primer/tokens"
import "jm:ui/windows"

import "../../human"
import "../../version"
import "../command"
import mark "../mark"
import "../msg"
import "../query"

// SIDE_WIDTH is the side column's width until it is dragged: the open directory's
// contents and the largest files. The sunburst takes the rest.
SIDE_WIDTH :: 400

// PAD is the window's margin. On the right it stops short of the side column's
// scroll boxes, so their bars sit flush with the window's edge, and the rows
// inside carry it instead, clear of the bar.
PAD :: f32(16)

// SIZE_WIDTH is the size column's width in a listing row.
SIZE_WIDTH :: 84

// fonts are the faces FONTS names, for whatever opens the window: jm:ui's default
// font at Primer's three weights, and again as the monospace face; then a face
// for each script it lacks that the system has (SCRIPT_FONTS), which fallbacks
// names. The caller deletes the slice.
fonts :: proc(allocator := context.allocator) -> []ops.Font_Ref {
	path := ui.default_font()
	out := make([dynamic]ops.Font_Ref, 0, 4 + len(SCRIPT_FONTS), allocator)
	weights := [3]f32{400, 500, 600}
	for w, i in weights {
		append(&out, ops.Font_Ref{id = ops.Font_Id(i), path = path, weight = w})
	}
	append(&out, ops.Font_Ref{id = 3, path = path, weight = 400})
	for candidates in SCRIPT_FONTS {
		for file in candidates {
			if os.exists(file) {
				append(&out, ops.Font_Ref{id = ops.Font_Id(len(out)), path = file, weight = 400})
				break
			}
		}
	}
	// Fewer script faces than SCRIPT_FONTS may be found; the slice is deleted at
	// its length, so it is given the length it is allocated with.
	shrink(&out)
	return out[:]
}

// fallbacks are the ids of the script faces in faces, as fonts made them, for
// the shaper to try in order for a character the asked-for face lacks. The
// caller deletes the slice.
fallbacks :: proc(faces: []ops.Font_Ref, allocator := context.allocator) -> []ops.Font_Id {
	ids := make([]ops.Font_Id, max(len(faces) - 4, 0), allocator)
	for &id, i in ids {
		id = faces[4 + i].id
	}
	return ids
}

/*
SCRIPT_FONTS are faces for the scripts the default font lacks that the window's
languages need, each a list of where it may be, the first found used: Chinese
and Japanese, then Korean where the first has no Hangul. Cyrillic needs none:
Liberation Sans, SF and Arial, the default fonts, have it. A collection's first
face is the one read, so Noto Sans CJK draws Han in its Japanese forms.
*/
SCRIPT_FONTS := [?][]string {
	{
		"/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc", // Arch
		"/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", // Debian, Ubuntu
		"/usr/share/fonts/google-noto-cjk/NotoSansCJK-Regular.ttc", // Fedora
		"/usr/share/fonts/truetype/wqy/wqy-microhei.ttc",
		"/System/Library/Fonts/Hiragino Sans GB.ttc",
		"C:/Windows/Fonts/msyh.ttc",
	},
	{"/System/Library/Fonts/AppleSDGothicNeo.ttc", "C:/Windows/Fonts/malgun.ttf"},
}

// Font ids main registers: Primer's three weights and a monospace face.
FONTS :: primer.Fonts {
	normal   = 0,
	medium   = 1,
	semibold = 2,
	mono     = 3,
}

Model :: struct {
	path:             ui.Text_State,
	// The location bar (location.odin): whether it is the field, whether the field
	// is still to take focus, how far its steps are scrolled, whether they follow
	// the deepest, the trail it shows, and whether the path last entered was too
	// long to send, which the status says.
	editing:          bool,
	path_long:        bool,
	status_open:      bool,
	edit_focus:       bool,
	location_offset:  f32,
	location_follow:  bool,
	trail:            [dynamic]query.Crumb, // the way to the directory shown, names owned
	trail_generation: u32,
	titled:           string, // the place the window is named after, owned
	// Searching (search.odin): whether the location bar is the search field,
	// what it holds, whether it is still to take focus, whether what was found
	// is laid out as a grid, how far it is scrolled, and the last term answered
	// in which scan, shown until the one typed is. Then the hit picked, by
	// node (0, the top, is never one), whether the keys are in the hits rather
	// than the field, whether to open the pick, whether to scroll it into
	// view, and how tall the hits' viewport was last frame.
	searching:        bool,
	search:           ui.Text_State,
	search_focus:     bool,
	search_grid:      bool,
	search_list:      ui.List_State,
	search_held:      string,
	search_scan:      u32,
	search_pick:      u32,
	search_keys:      bool,
	search_go:        bool,
	search_move:      bool,
	search_view:      f32,
	// The bar's field or the search closed from the keyboard, which was in it:
	// the magnifier takes the keyboard when next drawn, so it is not left on
	// the field that has gone.
	bar_focus:        bool,
	// dark is the appearance drawn. theme is the choice: Light and Dark stay,
	// and Unset and Auto follow the OS (settings.odin, apply_theme).
	dark:             bool,
	theme:            query.Theme_Choice,
	// told is whether the window was asked to match told_dark. The first
	// frame asks; a later frame asks when the appearance changes.
	told:             bool,
	told_dark:        bool,
	scheme:           primer.Scheme,
	// The directory shown, as an index into the tree of that generation. Each scan
	// fills a tree of its own, so on a new one the view returns to its top.
	generation:       u32,
	dir:              u32,
	scroll:           ui.Scroll_Offset,
	side:             ui.Scroll_Offset,
	// The pointer over the sunburst, and the size it was last drawn at, so a frame
	// can say what is under the pointer before it draws the disc.
	pointer:          ops.Point,
	inside:           bool,
	burst:            f32,
	// The way back and forth through the directories opened (actions.odin).
	back:             [dynamic]u32,
	forward:          [dynamic]u32,
	// The right-click menu, what it is about, and the questions it can ask.
	target:           Target,
	menu_open:        bool,
	menu_at:          ops.Point, // in the sunburst's space
	menu_arc:         u32, // the chart arc a key asked a menu for, until the chart has placed it
	menu_from:        Menu_From,
	trash_open:       bool,
	rename_open:      bool,
	rename:           ui.Text_State,
	rename_focus:     bool, // the rename field takes focus when next drawn
	rename_edited:    bool, // the name has been typed in since the dialog opened
	notice_seen:      u32, // the notice last made a toast
	recommend_open:   bool, // the product-link offer is on screen
	recommend_dismissed: bool, // dismissed, or already offered on a previous run
	recommend_notice: u32, // the notice the offer belongs to
	toasts:           primer.Toasts, // the notices floating over the window
	// The side column: its width as dragged (0 for SIDE_WIDTH), whether a drag has
	// folded it away, and the share of its height the contents list takes (0 for
	// SPLIT). The *_from fields are where a drag began.
	side_width:       f32,
	side_closed:      bool,
	side_from:        f32,
	split:            f32,
	split_from:       f32,
	// The sunburst's arcs as drawn last frame, by node, and the centre they were
	// drawn around (sunburst.odin ease); poses_next is the frame being drawn.
	poses:            map[u32]Pose,
	poses_next:       map[u32]Pose,
	poses_dir:        u32,
	poses_generation: u32,
	// How the directory shown is drawn, and the treemap's boxes as drawn last
	// frame by node, around which centre, in what room (treemap.odin).
	mode:             Mode,
	colour:           Colouring,
	// The type chips: those turned on, and the one under the pointer this frame.
	kinds_on:         bit_set[Kind],
	kind_hover:       Maybe(Kind),
	// The last rings and listing asked for that were answered, shown until the
	// directory just opened is (need_held).
	rings_held:       query.Rings,
	listing_held:     query.Listing,
	boxes:            map[u32]ops.Rect,
	boxes_next:       map[u32]ops.Rect,
	boxes_dir:        u32,
	boxes_generation: u32,
	tree_room:        ops.Size,
	// The folders opened in the chart's tree for a screen reader, by node, and the
	// centre and scan they were opened in (chart_tree.odin).
	said_open:        map[u32]bool,
	said_dir:         u32,
	said_generation:  u32,
	// The file last clicked in the treemap, by node (0 for none), and how long it has
	// waited for a double click (treemap.odin press_box).
	file_click:       u32,
	file_wait:        f32,
	// The entry the keys have picked in the chart, by node (0 for none), and whether
	// the pick stands for the pointer's: it does until the pointer moves
	// (chart_keys.odin).
	chart_pick:       u32,
	chart_keys:       bool,
	// The row hovered, in the contents or the largest files: the frame's rows say so
	// as they are drawn, after the chart, so the chart reads the last frame's.
	row_hover:        Hover,
	row_hover_next:   Hover,
	// Reclaim mode (reclaim.odin): what the person chose and unchose, its list's
	// scroll, and its two questions, the second about the Trash it names.
	reclaim_pick:     map[u32]bool,
	reclaim_scroll:   ui.List_State,
	clean_open:       bool,
	empty_open:       bool,
	trash_node:       u32,
	trash_bytes:      u64,
	// Colouring by change (change.odin): whether the menu of snapshots is open.
	since_open:       bool,
	// Exporting a report (export.odin): the dialog and what it was last set to,
	// whether the save dialog it opens is still asking where, the notice id
	// when Export was sent until the host takes it up, and the notice of each
	// file saved, by the toast that shows it.
	export_open:      bool,
	export_format:    command.Export_Format,
	export_reclaim:   bool,
	export_picking:   bool,
	export_sent:      Maybe(u32),
	saved_toasts:     map[int]u32,
	// The licence dialog (licence.odin): whether it is open, the licence pasted,
	// the offer count when one was sent until the host answers, whether it has
	// answered since the dialog opened, and where Buy goes ("" for BUY_URL).
	licence_open:     bool,
	licence_replace:  bool, // a licensed copy has opened its key field
	licence_focus:    bool, // the key field is asked to take focus
	licence_text:     ui.Text_State,
	licence_waiting:  Maybe(u32),
	licence_answered: bool,
	licence_refreshing: bool, // a saved-key refresh preserves any draft in the key field
	licence_why:      Maybe(msg.Msg), // why a paid feature opened it, nil for none
	pro_intent:       Pro_Intent, // a paid action waiting until Pro is open
	pro_intent_scan:  u32, // the scan that action was asked on
	compare_note:     Maybe(msg.Msg), // why Change was refused, until the next scan
	trial_seen:       bool, // the trial notice was dismissed
	renewal_seen:     bool, // the renewal notice was dismissed, until leita next starts
	trial_toast:      int,
	renewal_toast:    int,
	// The floating banners: the page shown, and whether the
	// storage warning on it was dismissed, until leita next starts.
	banner_at:        int,
	storage_seen:     bool,
	// A window too narrow for the side column shows it in the chart's place
	// while this is set (narrow_row).
	side_over:        bool,
	drawn:            bool, // a frame is done: no licence answer now means locked (unlocked)
	buy_url:          string,
	updates_open:     bool, // the Updates settings dialog
	about_open:       bool, // the About dialog (about.odin)
	record_open:      bool, // the History dialog (record.odin)
	record_list:      ui.List_State,
	record_entries:   [dynamic]Record_Entry, // Activity's lines, worked out for record_key
	record_key:       [3]i64,
	record_now:       i64, // the clock Activity names Today by, in Unix seconds; 0 reads it
	notices_open:     bool, // the licences of what leita is built on (about.odin)
	// The language in use and its text, whether the submenu of languages is open,
	// and the language the host was last told (language.odin).
	locale:           i18n.Locale,
	strings:          ^msg.Strings,
	language_open:    bool,
	locale_told:      Maybe(i18n.Locale),
	// What the person chose in an earlier run has been put in use, whether the
	// settings menu is open, and the dialog chosen from it (settings.odin).
	settings_read:    bool,
	// The caption in use (settings.odin): Unset until chosen or answered, whether
	// a command-line flag fixed it for the session, and the one the shell was last asked for.
	title_bar:        query.Title_Bar_Choice,
	title_bar_forced: bool,
	title_bar_told:   query.Title_Bar_Choice,
	settings_open:    bool,
	settings_dialog:  Settings_Dialog,
	// What automatic checks were set to until the host answers (about.odin).
	checks_want:      Maybe(bool),
	// The Monitoring dialog (monitor.odin): whether it is open, the place typed
	// to watch, the change count when one was sent until the host answers,
	// what the switch was set to by the change in flight, if that is what it
	// was, the same of the recorder's switch, and whether the host has answered
	// since the dialog opened.
	monitor_open:     bool,
	monitor_drawn:    bool, // drawn at least once; an open menu waits until then
	focus_field:      u8, // frames left to ask for the keyboard to go to the field of a place
	watch_text:       ui.Text_State,
	monitor_sent:     Maybe(u32),
	monitor_want:     Maybe(bool),
	limits_saving:    bool, // the alerts dialog's save is out: its answer says it was kept
	recorder_want:    Maybe(bool),
	monitor_answered: bool,
	monitor_part:     Monitor_Part, // where the last change was asked from
	// The alerts dialog (monitor.odin): whether it is open, for which place,
	// its fields, whether they last failed to read, and whether the keyboard
	// is yet to be taken to the first.
	limits_open:      bool,
	limits_fresh:     u8, // frames left to ask for the keyboard to go to the first field
	limits_place:     string,
	limit_warn:       ui.Text_State,
	limit_fail:       ui.Text_State,
	limit_free:       ui.Text_State,
	limit_days:       ui.Text_State,
	limit_growth:     bool,
	limits_bad:       Limit_Field, // the field that last failed to read
	// The dialog of alerts and webhooks: whether it is open and the part shown,
	// then the webhook field and whether the one typed may carry folder paths.
	hooks_open:       bool,
	hooks_tab:        Alerts_Tab,
	hook_text:        ui.Text_State,
	hook_paths:       bool,
	// A stop watching or webhook removal waiting to be confirmed.
	ask:              Monitor_Ask,
}

// model_init readies m to show path in locale, English unless the caller says.
model_init :: proc(m: ^Model, path: string, locale := i18n.Locale.English) {
	ui.text_set(&m.path, path)
	m.strings = new(msg.Strings)
	msg.init(m.strings, locale)
	m.locale = msg.locale(m.strings)
	m.dir = query.ROOT
	m.toasts.allocator = context.allocator
	m.export_format = .Pdf
	// The shop's sandbox, for a build that is tried against it.
	m.buy_url = os.get_env("LEITA_BUY_URL", context.allocator)
}

model_destroy :: proc(m: ^Model) {
	delete(m.titled)
	ui.text_destroy(&m.path)
	ui.text_destroy(&m.rename)
	ui.text_destroy(&m.licence_text)
	ui.text_destroy(&m.search)
	ui.text_destroy(&m.watch_text)
	ui.text_destroy(&m.limit_warn)
	ui.text_destroy(&m.limit_fail)
	ui.text_destroy(&m.limit_free)
	ui.text_destroy(&m.limit_days)
	ui.text_destroy(&m.hook_text)
	delete(m.limits_place)
	delete(m.ask.target)
	delete(m.search_held)
	delete(m.buy_url)
	free(m.strings)
	delete(m.back)
	delete(m.forward)
	delete(m.target.name)
	delete(m.target.path)
	delete(m.poses)
	delete(m.poses_next)
	delete(m.boxes)
	delete(m.boxes_next)
	delete(m.said_open)
	delete(m.reclaim_pick)
	delete(m.record_entries)
	delete(m.saved_toasts)
	primer.toasts_destroy(&m.toasts)
	forget_trail(m)
	delete(m.trail)
}

view :: proc(gtx: ^ui.Ctx, user: rawptr) {
	m := (^Model)(user)
	defer m.drawn = true
	recall_settings(gtx, m)
	apply_theme(m)
	theme: primer.Theme = m.dark ? .Dark : .Light
	m.scheme = primer.theme_scheme(theme)
	primer.use(&m.scheme, theme)
	// This frame's appearance. A choice made while the frame draws changes
	// m.dark after this, and is told next frame with the page that frame paints.
	tell_window(gtx, m)
	tell_title_bar(gtx, m)
	// primer's scheme is thread-local and m.scheme is the Model's: cleared on return,
	// so no thread reads a Model that has since gone (a test's, on the stack).
	defer primer.use(nil)
	primer.use_fonts(FONTS)
	// The frame's language, cleared on return: words must not outlive the Model.
	words = m.strings
	defer words = nil
	tell_language(gtx, m)
	ops.fill(
		gtx.scene,
		ops.Rect{0, 0, gtx.constraints.max.x, gtx.constraints.max.y},
		primer.color(.Bg_Color_Default),
	)

	prog, _ := ui.need(gtx, query.Progress{}, query.Progress_Result)
	if prog != nil && prog.generation != m.generation {
		m.generation = prog.generation
		m.dir = query.ROOT
		m.scroll = {}
		m.side = {}
		m.menu_open, m.trash_open, m.rename_open = false, false, false
		m.export_open = false
		m.path_long = false
		// The delete dialogs too: their Confirm would act on the new scan's
		// default selection, which the person has not seen.
		m.clean_open, m.empty_open = false, false
		m.trash_node, m.trash_bytes = 0, 0
		clear(&m.reclaim_pick)
		forget_history(m)
		m.pro_intent = .None
		m.compare_note = nil
	}
	resume_pro_intent(gtx, m)
	walk_history(gtx, m, prog)
	name_window(gtx, m, prog)
	// Last frame's hovered row is this frame's to show; a change needs the frame
	// that shows it.
	if m.row_hover != m.row_hover_next {
		ui.request_frame(gtx)
	}
	m.row_hover, m.row_hover_next = m.row_hover_next, {}
	// While a context menu is open the pointer is on the menu, so the entry it is
	// for stays lit in the chart: the menu says what it acts on.
	if m.menu_open && !m.target.hub && m.target.node != 0 {
		m.row_hover = hover_of(m.target.node)
	}

	// The floating banner and notices go first: an overlay stacks over those
	// recorded before it, so the menus of the caption bar and toolbar open over them.
	if prog == nil || !chart_lost(prog) || prog.problem == "" {
		banners(gtx, m, prog)
	}
	licence_notices(gtx, m)
	notice(gtx, m, prog.notice if prog != nil else {})

	// The caption is part of the client: a bar along the top (caption_bar)
	// holds the window's controls over the toolbar. Buttons the frame draws
	// go on last, over everything at the window's top right.
	top := PAD
	if in_caption(gtx) {
		caption_bar(gtx, m, prog)
		top = bar_height(gtx) + 12
	}
	defer if gtx.title_bar.drawn && gtx.title_bar.height > 0 {
		b := caption_buttons(gtx)
		windows.paint_caption_buttons(gtx, ui.id_mix(0, CAPTION_KEY), {b.x, b.y}, b.h, m.dark)
	}
	status(gtx, m, prog)
	// The content keeps the window's margin above the status bar too, so
	// nothing at its foot (the chart, the side column, Clean up) sits on the bar.
	ui.inset(gtx, {left = PAD, top = top, bottom = TOOL + PAD})
	ui.column(gtx, gap = 12, align = .Fill)
	if ui.inset(gtx, {right = PAD}) {
		if ui.column(gtx, gap = 12, align = .Fill) {
			toolbar(gtx, m, prog)
		}
	}
	note_recommend(m, prog)
	recommend_offer(gtx, m)
	licence_dialog(gtx, m)
	status_dialog(gtx, m, prog)
	if prog == nil || prog.generation == 0 {
		return
	}
	if chart_lost(prog) && prog.problem != "" {
		// In the chart's place, not above it: a banner in the status column would
		// move the chart, and a scan that failed before it read anything has none to
		// show. One that grew a tree keeps its chart, and says why in the status.
		if ui.inset(gtx, {right = PAD}) {
			failed_banner(gtx, prog)
		}
	} else {
		ui.flexible(gtx, 1)
		if term := search_term(m); term != "" {
			search_results(gtx, m, term)
		} else {
			chart_row(gtx, m)
		}
	}
	dialogs(gtx, m)
	reclaim_dialogs(gtx, m)
	export_dialog(gtx, m, prog)
	about_dialog(gtx, m)
	updates_dialog(gtx, m)
	record_dialog(gtx, m)
	notices_dialog(gtx, m)
	monitor_dialog(gtx, m)
}

// chart_lost is whether the scan failed with nothing read, so there is no chart to
// keep.
@(private)
chart_lost :: proc(prog: ^query.Progress_Result) -> bool {
	return prog.state == .Failed && prog.nodes == 0
}

/*
chart_row is the chart beside its side panel, the grip between them. The chart
takes what the grip and the side column leave, sized from this frame's width: a
weighted chart before them would take its share from the frame before
(ui.flexible), so on the frame a scan first lands in the side column would sit
past the window, and the Fill column, as wide as its widest row, would widen
every banner above it for that frame (card 814).
*/
@(private)
chart_row :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if side_narrow(gtx, m) {
		narrow_row(gtx, m)
		return
	}
	m.side_over = false
	ui.row(gtx, align = .Fill)
	was, was_shown := side_shown(gtx, m)
	offered := ui.offer(gtx).max.x
	if ui.is_finite(offered) {
		chart := max(offered - GRIP - (was if was_shown else 0), 1)
		if ui.sized(gtx, {min = {chart, 0}, max = {chart, ui.INF}}) {
			rings_panel(gtx, m)
		}
	} else {
		ui.flexible(gtx, 1)
		rings_panel(gtx, m)
	}
	// A drag moves the column on the frame it lands, as before, and the chart
	// follows on the next, which it asks for.
	side_grip(gtx, m)

	width, shown := side_shown(gtx, m)
	if width != was || shown != was_shown {
		ui.request_frame(gtx)
	}

	if shown {
		if ui.sized(gtx, {min = {width, 0}, max = {width, ui.INF}}) {
			side(gtx, m)
		}
	}
}

// --- the side column ----------------------------------------------------------

// side_narrow is whether the window is too narrow for the side column, folded
// by no choice of the person's: it has no room beside the chart, so the chart
// row offers it in the chart's place (narrow_row).
@(private)
side_narrow :: proc(gtx: ^ui.Ctx, m: ^Model) -> bool {
	width, _ := side_shown(gtx, m)
	return !m.side_closed && width < SIDE_MIN
}

// narrow_row is the chart row of a window with no room for the side column: the
// chart, or the column in its place, one at a time, a button above them to
// change from one to the other. There is no grip: there is nothing to resize.
@(private)
narrow_row :: proc(gtx: ^ui.Ctx, m: ^Model) {
	ui.column(gtx, gap = 8, align = .Fill)
	if ui.row(gtx, align = .Center) {
		label := tr(.Show_Chart) if m.side_over else tr(.Show_Contents)
		if primer.button(gtx, label, .Default, .Small) {
			m.side_over = !m.side_over
		}
	}
	ui.flexible(gtx, 1)
	if m.side_over {
		side(gtx, m)
	} else {
		rings_panel(gtx, m)
	}
}

// SIDE_MIN is the narrowest the side column is dragged to, and SIDE_FOLD the width
// below which a drag folds it away. SUNBURST_MIN is what the side column always
// leaves the sunburst. SPLIT is the share of the column's height the contents list
// takes until the grip between the lists is dragged, and LIST_MIN the least
// either list is given.
SIDE_MIN     :: f32(240)
SIDE_FOLD    :: f32(160)
SUNBURST_MIN :: f32(320)
SPLIT        :: f32(0.6)
LIST_MIN     :: f32(120)

// side_width is the width the side column is dragged to, or its default.
side_width :: proc(m: ^Model) -> f32 {
	return m.side_width if m.side_width > 0 else SIDE_WIDTH
}

/*
side_shown is the width the side column is drawn at in this window, and whether it
is drawn at all. It never takes so much the chart is left less than SUNBURST_MIN;
where that leaves it less than SIDE_MIN, it folds away until the window is wide
enough again, as a drag below SIDE_FOLD folds it, without forgetting its width.
*/
@(private)
side_shown :: proc(gtx: ^ui.Ctx, m: ^Model) -> (width: f32, shown: bool) {
	room := gtx.viewport.x - PAD - GRIP - SUNBURST_MIN
	width = min(side_width(m), room)
	return width, !m.side_closed && width >= SIDE_MIN
}

/*
side_grip is the grip between the sunburst and the side column. Dragged left
it widens the column, up to what leaves the sunburst SUNBURST_MIN; dragged right
it narrows it to SIDE_MIN, and past SIDE_FOLD the column folds away, live, so the
drag shows where it will end. Folded, the grip stays at the window's edge, and a
drag out of it brings the column back. A double click folds or unfolds it.
*/
@(private)
side_grip :: proc(gtx: ^ui.Ctx, m: ^Model) {
	value := tr(.Folded_Away) if m.side_closed else trf(gtx, .Points_Wide, int(side_width(m)))
	g := grip(gtx, .Horizontal, tr(.Resize_Panels), value)
	most := max(gtx.viewport.x - SUNBURST_MIN - GRIP - PAD, SIDE_MIN)
	switch {
	case g.double:
		m.side_closed = !m.side_closed
	case g.started:
		m.side_from = 0 if m.side_closed else side_width(m)
	case g.dragging:
		wanted := m.side_from - g.pull
		m.side_closed = wanted < SIDE_FOLD
		if !m.side_closed {
			m.side_width = clamp(wanted, SIDE_MIN, most)
		}
	case g.step != 0 && !m.side_closed:
		m.side_width = clamp(side_width(m) - g.step, SIDE_MIN, most)
	}
}

// side is the side column: the contents list above the largest files, the
// grip between them sharing its height.
@(private)
side :: proc(gtx: ^ui.Ctx, m: ^Model) {
	ui.inset(gtx, {left = 8})
	ui.column(gtx, align = .Fill)
	height := gtx.constraints.max.y
	if !ui.is_finite(height) {
		listing(gtx, m)
		largest(gtx, m)
		return
	}
	room := max(height - GRIP, 2 * LIST_MIN)
	share := m.split if m.split > 0 else SPLIT
	top := clamp(share * room, LIST_MIN, room - LIST_MIN)
	if ui.sized(gtx, {min = {0, top}, max = {ui.INF, top}}) {
		listing(gtx, m)
	}
	g := grip(gtx, .Vertical, tr(.Resize_Lists), trf(gtx, .Split_Contents, int(100 * top / room)))
	switch {
	case g.double:
		m.split = 0
	case g.started:
		m.split_from = top
	case g.dragging:
		m.split = clamp(m.split_from + g.pull, LIST_MIN, room - LIST_MIN) / room
	case g.step != 0:
		m.split = clamp(top + g.step, LIST_MIN, room - LIST_MIN) / room
	}
	ui.flexible(gtx, 1)
	largest(gtx, m)
}

// --- the bar along the top -----------------------------------------------------

// BAR_GAP is the space between the toolbar's parts, and the space kept
// clear of the caption buttons.
BAR_GAP :: f32(8)

// BAR is the caption bar's height when the frame draws the caption buttons
// (Title_Bar.drawn), as tall as they are. BAR_MAC is a unified macOS
// window's, the height of a toolbar beside the traffic lights.
BAR :: f32(32)
BAR_MAC :: f32(52)

// BAR_MARK is the mark's size in the caption bar, and BAR_INSET the bar's
// space before the mark and after the gear.
BAR_MARK :: f32(22)
BAR_INSET :: f32(10)

// BAR_DRAG is the width of bar kept free to drag the window by: tools
// collapse into the settings menu before they take it.
BAR_DRAG :: f32(140)

// DIVIDER is the rule between the caption buttons and the bar's own
// controls: BAR_GAP either side of it, DIVIDER tall.
DIVIDER :: f32(16)

// TOOL is a tool's size in the bar, and TOOL_GAP the space between tools.
TOOL :: tok.CONTROL_SMALL_SIZE
TOOL_GAP :: f32(2)

// BAR_NAME is the product's name in the caption bar.
@(private)
BAR_NAME :: tok.Type_Style {
	weight      = tok.BASE_TEXT_WEIGHT_SEMIBOLD,
	size        = 13,
	line_height = 20,
}

BADGE_TEXT :: tok.Type_Style {
	weight = tok.BASE_TEXT_WEIGHT_MEDIUM,
	size = 11,
	line_height = 16,
}

// CAPTION_KEY names the drawn caption buttons' tags.
@(private)
CAPTION_KEY :: u64(0x63617074)

// Bar_Tool is a tool the caption bar shows while it has room, in the order
// they collapse, last first: Theme goes first, Rescan last. Each is in the
// settings menu too, so a collapsed one is still to hand.
Bar_Tool :: enum u8 {
	Rescan,
	Export,
	Theme,
}

// Bar_Layout is where the caption bar's parts go, in window space.
Bar_Layout :: struct {
	height: f32,
	lead:   f32, // the mark's left edge
	nav_x:  f32, // back's left edge, forward after it
	free:    f32, // the first tool's left edge, where the drag after forward ends
	gear_x:  f32,
	divider: f32, // the rule's left edge, beside the caption buttons; 0 with none
	shown:   bit_set[Bar_Tool],
}

// bar_layout lays out a caption bar width wide and height tall around the
// caption buttons, on whichever side they are, with a rule between them and
// the bar's controls. name is the product name's width. The tools that fit
// beside the gear with BAR_DRAG left over are shown, by priority.
bar_layout :: proc(width, height: f32, buttons: ops.Rect, name: f32) -> (l: Bar_Layout) {
	l.height = height
	l.lead = BAR_INSET
	right := width - BAR_INSET
	if buttons.w > 0 && buttons.h > 0 {
		rule := tok.BORDER_WIDTH_THIN
		if buttons.x <= width / 2 {
			l.divider = buttons.x + buttons.w + BAR_GAP
			l.lead = l.divider + rule + BAR_GAP
		} else {
			l.divider = buttons.x - BAR_GAP - rule
			right = l.divider - BAR_GAP
		}
	}
	l.nav_x = l.lead + BAR_MARK + BAR_GAP + name + 2 * BAR_GAP
	nav_end := l.nav_x + 2 * TOOL + TOOL_GAP
	l.gear_x = right - TOOL
	room := l.gear_x - TOOL_GAP - nav_end - BAR_DRAG
	used: f32
	for t in Bar_Tool {
		if used + TOOL + TOOL_GAP > room {
			break
		}
		used += TOOL + TOOL_GAP
		l.shown += {t}
	}
	l.free = l.gear_x - used
	return
}

// in_caption is whether the window's caption is the client's.
@(private)
in_caption :: proc(gtx: ^ui.Ctx) -> bool {
	return gtx.title_bar.height > 0
}

// bar_height is the caption bar's height: BAR when the frame draws the
// caption buttons, BAR_MAC on macOS, else the platform's caption and at
// least BAR.
@(private)
bar_height :: proc(gtx: ^ui.Ctx) -> f32 {
	if gtx.title_bar.drawn {
		return BAR
	}
	when ODIN_OS == .Darwin {
		return max(gtx.title_bar.height, BAR_MAC)
	} else {
		return max(gtx.title_bar.height, BAR)
	}
}

// caption_buttons is the caption buttons in window space: the ones the
// frame draws, at its top right, or the platform's.
@(private)
caption_buttons :: proc(gtx: ^ui.Ctx) -> ops.Rect {
	if !gtx.title_bar.drawn {
		return gtx.title_bar.buttons
	}
	w := windows.caption_width(gtx)
	return {gtx.viewport.x - w, 0, w, BAR}
}

// caption_bar is the bar along the top of a window whose caption is the
// client's: the mark and the product, back and forward, the place scanned
// in the middle, then the tools that fit (bar_layout) and the gear, whose
// menu holds the rest. All but the controls drags the window.
@(private)
caption_bar :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	w := gtx.viewport.x
	h := bar_height(gtx)
	name := design.layout_style(gtx, version.PRODUCT, BAR_NAME, primer.font_for(gtx, BAR_NAME.weight))
	badge := licence_badge_label(gtx)
	badge_width := licence_badge_width(gtx, badge)
	l := bar_layout(w, h, caption_buttons(gtx), name.width + (BAR_GAP + badge_width if badge_width > 0 else 0))
	nav_end := l.nav_x + 2 * TOOL + TOOL_GAP
	top := (h - TOOL) / 2
	tools_end := l.gear_x + TOOL

	ui.overlay(gtx, cs = {min = {w, h}, max = {w, h}})
	ops.fill(gtx.scene, ops.Rect{0, h - tok.BORDER_WIDTH_THIN, w, tok.BORDER_WIDTH_THIN}, primer.color(.Border_Color_Muted))
	when ODIN_OS != .Darwin {
		if l.divider > 0 {
			rule := ops.Rect{l.divider, (h - DIVIDER) / 2, tok.BORDER_WIDTH_THIN, DIVIDER}
			ops.fill(gtx.scene, rule, primer.color(.Border_Color_Default))
		}
	}
	name_at := ops.Point{l.lead + BAR_MARK + BAR_GAP, (h - name.height) / 2}
	// The licence badge is a button: its column is left out of the drag,
	// which the platform hit-tests ahead of the client.
	badge_x := name_at.x + name.width + BAR_GAP
	if badge_width > 0 {
		offer_drag(gtx, {0, 0, badge_x, h})
		offer_drag(gtx, {badge_x + badge_width, 0, l.nav_x - badge_x - badge_width, h})
	} else {
		offer_drag(gtx, {0, 0, l.nav_x, h})
	}
	offer_drag(gtx, {nav_end, 0, l.free - nav_end, h})
	offer_drag(gtx, {tools_end, 0, w - tools_end, h})

	mark.draw(gtx, {l.lead, (h - BAR_MARK) / 2}, BAR_MARK, primer.color(.Fg_Color_Default), mark.SEA)
	design.draw_paragraph(gtx, name, name_at, primer.color(.Fg_Color_Default))
	ops.tag(gtx.scene, ui.id_mix(0, CAPTION_KEY + 1), version.PRODUCT, {name_at.x, name_at.y, name.width, name.height})

	// The place scanned, centred in the window, where it clears both sides.
	if prog != nil && prog.target != "" {
		place := filepath.base(human.shown(prog.target))
		st := tok.TEXT_BODY_SHORTHAND_SMALL
		para := design.layout_style(gtx, place, st, primer.font_for(gtx, st.weight))
		x := (w - para.width) / 2
		if x > nav_end + BAR_GAP && x + para.width < l.free - BAR_GAP {
			design.draw_paragraph(gtx, para, {x, (h - para.height) / 2}, primer.color(.Fg_Color_Muted))
		}
	}

	ui.stack(gtx)
	if ui.inset(gtx, {left = badge_x, top = (h - 24) / 2}) {
		licence_badge(gtx, m, badge)
	}
	// Disabled, not inactive: an inactive invisible button is filled, and a
	// step that goes nowhere should read as the glyph alone.
	open := !dialog_open(m)
	if ui.inset(gtx, {left = l.nav_x, top = top}) {
		if ui.row(gtx, gap = TOOL_GAP, align = .Center) {
			back := primer.Interaction.Live if open && len(m.back) > 0 else .Disabled
			if primer.icon_button(gtx, .Arrow_Left, tr(.Back), .Invisible, .Small, state = back) {
				go_back(m)
			}
			forward := primer.Interaction.Live if open && len(m.forward) > 0 else .Disabled
			if primer.icon_button(gtx, .Arrow_Right, tr(.Forward), .Invisible, .Small, state = forward) {
				go_forward(m)
			}
		}
	}
	if ui.inset(gtx, {left = l.free, top = top}) {
		if ui.row(gtx, gap = TOOL_GAP, align = .Center) {
			for t in l.shown {
				bar_tool(gtx, m, prog, t)
			}
			settings_menu(gtx, m, prog, .Small)
		}
	}
}

// bar_tool is one of the caption bar's tools.
@(private)
bar_tool :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result, t: Bar_Tool) {
	live :: proc(ok: bool) -> primer.Interaction {
		return .Live if ok else .Disabled
	}
	open := !dialog_open(m)
	switch t {
	case .Rescan:
		if prog != nil && prog.state == .Scanning {
			if primer.icon_button(gtx, .Square_Fill, tr(.Stop), .Invisible, .Small, state = live(open)) {
				ui.command(gtx, command.Command(command.Stop{}))
			}
		} else if primer.icon_button(gtx, .Sync, tr(.Rescan), .Invisible, .Small, state = live(open && can_rescan(prog))) {
			rescan(gtx, prog)
		}
	case .Export:
		scanned := prog != nil && prog.generation != 0
		busy := scanned && exporting(m, prog)
		name := tr(.Exporting) if busy else tr(.Export)
		done := scanned && prog.state == .Done
		if primer.icon_button(gtx, .Download, name, .Invisible, .Small, loading = busy, state = live(open && done)) {
			export_show(gtx, m)
		}
	case .Theme:
		if primer.icon_button(gtx, .Moon if m.dark else .Sun, tr(.Theme), .Invisible, .Small, state = live(open)) {
			set_theme(gtx, m, .Light if m.dark else .Dark)
		}
	}
}

// toolbar is the top row. Under a caption bar it is the location alone,
// the bar having the rest; otherwise the mark, the product, the location
// and the gear.
@(private)
toolbar :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	if in_caption(gtx) {
		if prog == nil || prog.generation == 0 {
			if ui.row(gtx, gap = BAR_GAP, align = .Center) {
				ui.flexible(gtx, 1)
				location_bar(gtx, m, prog)
				if primer.button(gtx, tr(.Scan), .Primary, .Small) {
					scan_typed(gtx, m)
				}
			}
		} else {
			location_bar(gtx, m, prog)
		}
		return
	}
	if ui.row(gtx, gap = BAR_GAP, align = .Center) {
		logo(gtx)
		title(gtx, version.PRODUCT)
		licence_badge(gtx, m, licence_badge_label(gtx))
		ui.spacer(gtx, BAR_GAP)
		badge := licence_badge_label(gtx)
		name := design.layout_style(gtx, version.PRODUCT, TITLE, primer.font_for(gtx, TITLE.weight))
		action_width := TOOL
		if prog == nil || prog.generation == 0 {
			action_width = text_width(gtx, tr(.Scan), .Small) + 24
		}
		room := max(0, gtx.viewport.x - 2 * PAD - LOGO - name.width - licence_badge_width(gtx, badge) - 6 * BAR_GAP - TOOL - action_width)
		if ui.sized(gtx, {min = {room, 0}, max = {room, ui.INF}}) {
			location_bar(gtx, m, prog)
		}
		if prog == nil || prog.generation == 0 {
			if primer.button(gtx, tr(.Scan), .Primary, .Small) {
				scan_typed(gtx, m)
			}
		} else {
			scan_control(gtx, m, prog)
		}
		settings_menu(gtx, m, prog)
	}
}

// licence_badge_label follows the host's grant, including an active trial.
@(private)
licence_badge_label :: proc(gtx: ^ui.Ctx) -> string {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	if r == nil {
		return ""
	}
	if !r.unlocked {
		return tr(.Badge_Free)
	}
	if !r.licensed && r.trial_left > 0 {
		return tr(.Badge_Trial)
	}
	return tr(.Badge_Pro)
}

@(private)
licence_badge_width :: proc(gtx: ^ui.Ctx, label: string) -> f32 {
	if label == "" {
		return 0
	}
	para := design.layout_style(gtx, label, BADGE_TEXT, primer.font_for(gtx, BADGE_TEXT.weight))
	return para.width + 12
}

@(private)
licence_badge :: proc(gtx: ^ui.Ctx, m: ^Model, label: string, loc := #caller_location) {
	if label == "" {
		return
	}
	p := ui.widget_open(gtx, loc = loc)
	para := design.layout_style(gtx, label, BADGE_TEXT, primer.font_for(gtx, BADGE_TEXT.weight))
	box := ops.Rect{0, 0, para.width + 12, 24}
	state := design.Interaction.Live if !dialog_open(m) else .Disabled
	c := design.control(gtx, p.id, box, state)
	ops.fill(gtx.scene, ops.Round_Rect{{0, 2, box.w, 20}, 6}, primer.color(.Bg_Color_Muted))
	if c.hovered || c.pressed {
		ops.fill(gtx.scene, ops.Round_Rect{box, 6}, primer.color(.Button_Invisible_Bg_Color_Active if c.pressed else .Button_Invisible_Bg_Color_Hover))
	}
	colour := primer.color(.Fg_Color_Muted) if label == tr(.Badge_Free) else (ops.Color{70, 185, 197, 255} if m.dark else mark.SEA)
	design.draw_paragraph(gtx, para, {6, (24 - para.height) / 2}, colour)
	design.paint_focus_visible_ring(gtx, c, box, design.corners_all(6), primer.focus_outline())
	design.listen(gtx, c.st, p.id, box, design.CLICK_KINDS, .Pointer)
	ops.tag(gtx.scene, p.id, label)
	ui.semantics(gtx, &p, {role = .Button, label = label})
	ui.widget_close(gtx, &p, {size = {box.w, box.h}})
	if c.clicked {
		licence_show(m)
	}
}

// offer_drag offers r, in window space, as a drag. Where r meets
// the caption buttons, only the parts outside them are offered.
@(private)
offer_drag :: proc(gtx: ^ui.Ctx, r: ops.Rect) {
	if r.w <= 0 || r.h <= 0 {
		return
	}
	b := caption_buttons(gtx)
	if !rect_meets(r, b) {
		ui.window_drag(gtx, r)
		return
	}
	if b.x > r.x {
		ui.window_drag(gtx, {r.x, r.y, min(b.x, r.x + r.w) - r.x, r.h})
	}
	right := b.x + b.w
	end := r.x + r.w
	if right < end {
		ui.window_drag(gtx, {right, r.y, end - right, r.h})
	}
	x0 := max(r.x, b.x)
	x1 := min(end, right)
	if x1 <= x0 {
		return
	}
	if b.y > r.y {
		ui.window_drag(gtx, {x0, r.y, x1 - x0, min(b.y, r.y + r.h) - r.y})
	}
	bottom := b.y + b.h
	low := r.y + r.h
	if bottom < low {
		ui.window_drag(gtx, {x0, bottom, x1 - x0, low - bottom})
	}
}

// rect_meets is whether a and b share any area.
@(private)
rect_meets :: proc(a, b: ops.Rect) -> bool {
	return (
		a.w > 0 &&
		a.h > 0 &&
		b.w > 0 &&
		b.h > 0 &&
		a.x < b.x + b.w &&
		b.x < a.x + a.w &&
		a.y < b.y + b.h &&
		b.y < a.y + a.h)
}

/*
location_bar is the location bar, or the search field in its place. While it
shows the trail, a folder button and the magnifier sit inside its right end,
drawn over the trail, which keeps TRAIL_BUTTON clear there for each: the folder
opens the platform's folder dialog and scans what it chooses, the magnifier
turns the bar into the search field. The editable field keeps both buttons
inside its well too.
*/
@(private)
location_bar :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	take_scan_pick(gtx, m)
	ui.row(gtx, gap = 8, align = .Center)
	if m.searching {
		search_field(gtx, m)
		return
	}
	width := gtx.constraints.max.x
	magnifier := prog != nil && prog.generation != 0
	shows := trail_shows(m, prog)
	if !ui.is_finite(width) {
		location(gtx, m, prog)
	} else if shows {
		room := trail_room(magnifier)
		ui.stack(gtx)
		if ui.sized(gtx, {min = {width, 0}, max = {width, ui.INF}}) {
			location(gtx, m, prog, room)
		}
		size := f32(24)
		x := width - LOCATION_FOLDER_INSET
		if !magnifier {
			x = width - LOCATION_ACTION_INSET - size
		}
		top := (LOCATION_HEIGHT - size) / 2
		if ui.inset(gtx, {left = x, top = top}) {
			if clicked, _ := location_icon_button(gtx, .File_Directory, tr(.Scan_Choose)); clicked {
				ui.pick_folder(gtx, SCAN_PICK, prog.target)
			}
		}
		if magnifier {
			if ui.inset(gtx, {left = x + TRAIL_BUTTON, top = top}) {
				clicked, id := location_icon_button(
					gtx,
					.Search,
					tr(.Search),
					trf(gtx, .Name_Keys, tr(.Search), SEARCH_KEYS),
				)
				if clicked {
					open_search(m)
				}
				refocus_magnifier(gtx, m, id)
			}
		}
	} else {
		location(gtx, m, prog)
	}
	// A field that closed this frame brings the trail back next frame, and
	// with it the magnifier inside the bar, a widget of its own: the focus
	// is asked for again then.
	if !m.editing && trail_shows(m, prog) == shows {
		m.bar_focus = false
	}
}

// trail_room is the room the trail keeps clear at its end for its buttons:
// the folder, and the magnifier when there is one.
@(private)
trail_room :: proc(magnifier: bool) -> f32 {
	return TRAIL_GAP + TRAIL_BUTTON * (2 if magnifier else 1) + 1
}

// refocus_magnifier gives the keyboard back to the magnifier just drawn when a
// bar field closes. Not while a dialog is open or one the settings menu chose
// is about to: the keyboard is the dialog's.
@(private)
refocus_magnifier :: proc(gtx: ^ui.Ctx, m: ^Model, id: ops.Area_Id = 0) {
	if m.bar_focus && !m.editing && !dialog_open(m) && m.settings_dialog == .None {
		ui.focus_request(gtx, id if id != 0 else ui.last_widget(gtx).id)
	}
}

// --- how the scan is going -----------------------------------------------------

// status is a fixed-height bar across the bottom of the window.
@(private)
status :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	layer := ui.overlay_open(gtx, cs = ui.exact(gtx.viewport), root = true)
	defer ui.close(&layer)
	if ui.inset(gtx, {top = gtx.viewport.y - TOOL}) {
		if ui.sized(gtx, {min = {gtx.viewport.x, TOOL}, max = {gtx.viewport.x, TOOL}}) {
			ops.fill(gtx.scene, ops.Rect{0, 0, gtx.viewport.x, TOOL}, primer.color(.Bg_Color_Default))
			ops.fill(gtx.scene, ops.Rect{0, 0, gtx.viewport.x, 1}, primer.color(.Border_Color_Muted))
			if ui.inset(gtx, {left = PAD, right = PAD}) {
				if prog == nil || prog.generation == 0 {
					if m.path_long { path_long_line(gtx) } else {
						if ui.stack(gtx) {
							primer.truncate(gtx, tr(.Status_Empty), max_width = gtx.viewport.x - 2 * PAD, inline = true, color = primer.color(.Fg_Color_Muted))
							primer.tooltip(gtx, tr(.Status_Empty), ui.last_widget(gtx))
						}
					}
				} else {
					state_line(gtx, m, prog)
				}
			}
		}
	}
}

// scan_typed scans the path the bar holds, as Enter in it does; with none, it
// asks for a folder.
@(private)
scan_typed :: proc(gtx: ^ui.Ctx, m: ^Model) {
	path := strings.trim_space(ui.text_string(&m.path))
	req := command.Scan {
		path = command.text_make(path),
	}
	switch {
	case path == "":
		ui.pick_folder(gtx, SCAN_PICK, "")
	case req.path.cut:
		m.path_long = true
	case:
		ui.command(gtx, command.Command(req))
		m.editing, m.path_long = false, false
	}
}

// Banner_Kind is a floating banner, in the order of
// their severity: the storage warning, then a release.
@(private)
Banner_Kind :: enum u8 {
	Storage,
	Update,
}

// banner_kinds is the banners that apply now, most severe first.
@(private)
//review:ignore odin-allocator-parameter the frame's allocator is gtx.allocator, as in every proc of this file that builds a frame list
banner_kinds :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) -> []Banner_Kind {
	out := make([dynamic]Banner_Kind, gtx.allocator)
	if prog != nil && prog.storage_problem != "" && !m.storage_seen {
		append(&out, Banner_Kind.Storage)
	}
	up, _ := ui.need(gtx, query.Update{}, query.Update_Result)
	if up != nil && up.notice && up.latest != "" {
		append(&out, Banner_Kind.Update)
	}
	return out[:]
}

/*
banners is the floating slot for notices: the most severe that
applies, and, when others do too, "1 of 3" with a button to the next, so the
chart keeps its room. A banner that can be dismissed is, on its own ×, and the
slot then shows what is left.
*/
@(private)
banners :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	kinds := banner_kinds(gtx, m, prog)
	if len(kinds) == 0 {
		return
	}
	// Banners float over the content and never change the chart's bounds.
	layer := ui.overlay_open(gtx, cs = ui.exact(gtx.viewport), root = true)
	defer ui.close(&layer)
	width := min(f32(440), gtx.viewport.x - 2 * PAD)
	if ui.inset(gtx, {left = max(gtx.viewport.x - width - PAD, PAD), top = banner_top(gtx)}) {
		if ui.sized(gtx, {min = {width, 0}, max = {width, ui.INF}}) {
			banner_body(gtx, m, prog, kinds)
		}
	}
}

// Keep the floating banner below the path and compact status.
@(private)
banner_top :: proc(gtx: ^ui.Ctx) -> f32 {
	top := PAD
	if in_caption(gtx) {
		top = bar_height(gtx) + 12
	}
	return top + LOCATION_HEIGHT + 12
}

@(private)
banner_body :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result, kinds: []Banner_Kind) {
	m.banner_at = clamp(m.banner_at, 0, len(kinds) - 1)
	// The pager sits beside the dismiss control.
	ui.column(gtx, gap = 4, align = .Fill)
	pager: Banner_Pager
	pg: ^Banner_Pager
	if len(kinds) > 1 {
		pager = {m, len(kinds)}
		pg = &pager
	}
	switch kinds[m.banner_at] {
	case .Storage:
		args := pager_args(gtx, pg)
		if primer.banner(
			gtx,
			tr(.Storage_Unkept),
			safe(gtx, prog.storage_problem),
			.Warning,
			dismissible = true,
			trailing = args.draw,
			trailing_user = args.user,
			trailing_width = args.width,
		) == .Dismiss {
			m.storage_seen = true
		}
	case .Update:
		update_notice(gtx, pg)
	}
}

// Banner_Pager is the slot's "1 of N" and its button to the next banner.
@(private)
Banner_Pager :: struct {
	m: ^Model,
	n: int,
}

@(private)
Pager_Args :: struct {
	draw:  proc(gtx: ^ui.Ctx, user: rawptr),
	user:  rawptr,
	width: f32,
}

// pager_args is pg as the trailing content of a primer.banner: nothing for nil.
@(private)
pager_args :: proc(gtx: ^ui.Ctx, pg: ^Banner_Pager) -> Pager_Args {
	if pg == nil {
		return {}
	}
	label := trf(gtx, .Banner_Page, pg.m.banner_at + 1, pg.n)
	return {draw_pager, pg, text_width(gtx, label, .Small) + 4 + TOOL}
}

@(private)
draw_pager :: proc(gtx: ^ui.Ctx, user: rawptr) {
	pg := (^Banner_Pager)(user)
	ui.row(gtx, gap = 4, align = .Center)
	primer.text(
		gtx,
		trf(gtx, .Banner_Page, pg.m.banner_at + 1, pg.n),
		.Small,
		color = primer.color(.Fg_Color_Muted),
	)
	if primer.icon_button(gtx, .Chevron_Right, tr(.Banner_Next), .Invisible, .Small) {
		pg.m.banner_at = (pg.m.banner_at + 1) % pg.n
	}
}

// failed_banner is what stands in a chart's place when a scan failed with nothing
// read: why, and the two ways on, the same place again or another.
@(private)
failed_banner :: proc(gtx: ^ui.Ctx, prog: ^query.Progress_Result) {
	switch primer.banner(
		gtx,
		tr(.Scan_Failed),
		safe(gtx, prog.problem),
		.Critical,
		primary = tr(.Try_Again) if can_rescan(prog) else "",
		secondary = tr(.Scan_Choose),
	) {
	case .Primary:
		rescan(gtx, prog)
	case .Secondary:
		ui.pick_folder(gtx, SCAN_PICK, prog.target)
	case .Dismiss, .None:
	}
}

// state_line shows the scan state and counters, with issues at the right.
@(private)
state_line :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	ui.row(gtx, gap = 8, align = .Center)
	state_width: f32
	if prog.state != .Idle {
		ui.stack(gtx)
		tip: string
		switch prog.state {
		case .Scanning:
			state_width = 16
			tip = tr(.Tip_Scanning)
			primer.spinner(gtx, .Small, label = tr(.Scanning))
		case .Done:
			state_width = text_width(gtx, tr(.Done), .Small, .Medium) + 12
			tip = tr(.Tip_Done)
			primer.label(gtx, tr(.Done), .Success)
		case .Stopped:
			state_width = text_width(gtx, tr(.Stopped), .Small, .Medium) + 12
			tip = tr(.Tip_Stopped)
			primer.label(gtx, tr(.Stopped), .Attention)
		case .Failed:
			state_width = text_width(gtx, tr(.Failed), .Small, .Medium) + 12
			tip = tr(.Tip_Failed)
			primer.label(gtx, tr(.Failed), .Danger)
		case .Idle:
		}
		primer.tooltip(gtx, tip, ui.last_widget(gtx))
	}
	msgs := status_messages(gtx, m, prog)
	Metric :: struct {
		label, tip: string,
	}
	metrics := make([dynamic]Metric, gtx.allocator)
	if !chart_lost(prog) {
		append(&metrics, Metric{trf(gtx, .Count_Items, int(prog.nodes)), tr(.Tip_Items)})
		append(&metrics, Metric{trf(gtx, .Count_Scanned, human.bytes(prog.bytes)), tr(.Tip_Scanned)})
	}
	if prog.disk_total > 0 {
		free := min(prog.disk_free, prog.disk_total)
		append(&metrics, Metric{trf(gtx, .Count_Used, human.bytes(prog.disk_total - free)), tr(.Tip_Used)})
		append(&metrics, Metric{trf(gtx, .Count_Available, human.bytes(free)), tr(.Tip_Free)})
	}
	append(&metrics, Metric{trf(gtx, .Count_Seconds, fmt.tprintf("%.1f", prog.seconds)), tr(.Tip_Elapsed)})
	// The saved-scan cue shares this bar, so folder colouring does not grow a
	// legend row and the chart keeps the room the type chips take.
	cue := baseline_cue(gtx, m)
	cue_room := f32(0)
	if cue != "" {
		cap := max(f32(64), gtx.viewport.x * 0.46)
		cue_room = min(text_width(gtx, cue, .Small), cap)
	}
	room := max(0, gtx.viewport.x - 2 * PAD - state_width - (8 if state_width > 0 else 0) - (32 if len(msgs) > 0 else 0) - f32(len(metrics) - 1) * 8 - cue_room - (8 if cue_room > 0 else 0))
	total: f32
	for metric in metrics {
		total += text_width(gtx, metric.label)
	}
	for metric in metrics {
		width := text_width(gtx, metric.label) * min(1, room / max(1, total))
		if ui.stack(gtx) {
			primer.truncate(gtx, metric.label, max_width = width, inline = true, color = primer.color(.Fg_Color_Muted))
			primer.tooltip(gtx, strings.concatenate({metric.label, "\n", metric.tip}, gtx.allocator), ui.last_widget(gtx))
		}
	}
	if cue != "" {
		if ui.stack(gtx) {
			primer.truncate(gtx, cue, max_width = cue_room, inline = true, size = .Small, color = primer.color(.Fg_Color_Muted))
			primer.tooltip(gtx, cue, ui.last_widget(gtx))
		}
	}
	ui.flexible(gtx, 1)
	ui.spacer(gtx, 0)
	if len(msgs) > 0 {
		//review:ignore odin-allocator-parameter the frame's allocator is gtx.allocator, as in every proc of this file that builds a frame list
		parts := make([dynamic]string, gtx.allocator)
		for item in msgs {
			append(&parts, item.text)
			if item.detail != "" && item.detail != item.text {
				append(&parts, item.detail)
			}
		}
		if ui.stack(gtx) {
			detail := strings.join(parts[:], "\n", gtx.allocator)
			if status_alert(gtx, primer.color(.Fg_Color_Danger if msgs[0].danger else .Fg_Color_Attention), msgs[0].text, detail, !dialog_open(m)) {
				m.status_open = true
			}
			primer.tooltip(gtx, detail, ui.last_widget(gtx))
		}
	}
}

// scan_control is the Stop button while a scan runs, and Rescan once it has: one
// slot, TOOL square, so the line does not shift when the scan ends.
@(private)
scan_control :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	open := !dialog_open(m)
	if prog.state == .Scanning {
		if primer.icon_button(gtx, .Square_Fill, tr(.Stop), .Invisible, .Small, state = .Live if open else .Disabled) {
			ui.command(gtx, command.Command(command.Stop{}))
		}
		return
	}
	live := open && can_rescan(prog)
	if primer.icon_button(gtx, .Sync, tr(.Rescan), .Invisible, .Small, state = .Live if live else .Disabled) {
		rescan(gtx, prog)
	}
}

// Status_Message is one status detail: a warning, in
// the attention colour behind an alert, or a plain muted note. detail is what
// its tooltip adds, "" for nothing.
@(private)
Status_Message :: struct {
	text:    string,
	detail:  string,
	warning: bool,
	danger:  bool, // a warning that is an error
	unread:  bool, // the count of folders not read, which the Issues dialog lists
}

// status_messages is what the status can report, the most pressing first:
// that the scan failed or was stopped and the chart is short for it; folders
// the scan could not open; that a raw read would be far faster. A scan that
// failed with nothing read shows a banner.
@(private)
status_messages :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	prog: ^query.Progress_Result,
) -> []Status_Message {
	msgs := make([dynamic]Status_Message, gtx.allocator)
	switch {
	case prog.state == .Failed && !chart_lost(prog):
		why := trf(gtx, .Scan_Failed_Why, safe(gtx, prog.problem))
		append(&msgs, Status_Message{text = why, detail = why, warning = true, danger = true})
	case prog.state == .Stopped:
		append(&msgs, Status_Message{text = tr(.Stopped_Incomplete), warning = true})
	}
	if m.path_long {
		append(&msgs, Status_Message{text = tr(.Path_Too_Long), warning = true})
	}
	if prog.unread > 0 {
		append(&msgs, Status_Message{text = trf(gtx, .Unread_Folders, int(prog.unread)), warning = true, unread = true})
	}
	if prog.slow {
		append(&msgs, Status_Message{text = tr(.Slow_Hint), warning = true})
	}
	return msgs[:]
}

// path_long_line is the status before any scan, when the path typed was too long:
// the warning mark and the reason, in the place of the invitation to name a
// directory.
@(private)
path_long_line :: proc(gtx: ^ui.Ctx) {
	fg := primer.color(.Fg_Color_Attention)
	ui.row(gtx, gap = 8, align = .Center)
	alert(gtx, fg)
	if ui.stack(gtx) {
		primer.truncate(gtx, tr(.Path_Too_Long), max_width = gtx.viewport.x - 2 * PAD - 32, inline = true, color = fg)
		primer.tooltip(gtx, tr(.Path_Too_Long), ui.last_widget(gtx))
	}
}

// The warning mark has a full control target while the glyph stays compact.
@(private)
status_alert :: proc(gtx: ^ui.Ctx, fg: ops.Color, label, detail: string, enabled: bool) -> bool {
	p := ui.widget_open(gtx)
	box := ops.Rect{0, 0, 24, 24}
	c := design.control(gtx, p.id, box, .Live if enabled else .Disabled)
	if c.hovered || c.pressed {
		ops.fill(gtx.scene, ops.Round_Rect{box, 6}, primer.color(
			.Button_Invisible_Bg_Color_Active if c.pressed else .Button_Invisible_Bg_Color_Hover,
		))
	}
	primer.icon(gtx, .Alert_Fill, {6, 6}, 12, fg)
	design.paint_focus_visible_ring(gtx, c, box, design.corners_all(6), primer.focus_outline())
	design.listen(gtx, c.st, p.id, box, design.CLICK_KINDS, .Pointer)
	ops.tag(gtx.scene, p.id, label)
	ui.semantics(gtx, &p, {role = .Button, label = detail})
	ui.widget_close(gtx, &p, {size = {24, 24}})
	return c.clicked
}

@(private)
status_dialog :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	if !m.status_open {
		return
	}
	if prog == nil || prog.generation == 0 {
		m.status_open = false
		return
	}
	msgs := status_messages(gtx, m, prog)
	if len(msgs) == 0 {
		m.status_open = false
		return
	}
	unread: ^query.Unread_Folders_Result
	if prog.unread > 0 {
		answer, _ := ui.need(gtx, query.Unread_Folders{generation = prog.generation}, query.Unread_Folders_Result)
		if answer != nil && answer.generation == prog.generation && len(answer.paths) > 0 {
			unread = answer
		}
	}
	close, again := false, false
	buttons := [2]primer.Dialog_Button {
		{content = tr(.Close), clicked = &close},
		{content = tr(.Rescan), type = .Primary, trailing = .Sync, disabled = !can_rescan(prog), clicked = &again},
	}
	count := fmt.aprint(prog.unread, allocator = gtx.allocator) if prog.unread > 0 else ""
	if primer.dialog(gtx, &m.status_open, tr(.Status_Warnings), subtitle = count, subtitle_inline = true, footer = buttons[:], narrow = .Fullscreen) {
		gap := gap_in(gtx, 12)
		ui.column(gtx, gap = gap, align = .Fill)
		// What sits over the list and does not scroll with it.
		static: f32
		//review:ignore odin-allocator-parameter the frame's allocator is gtx.allocator, as in every proc of this file that builds a frame list
		scan := make([dynamic]Status_Message, gtx.allocator)
		for item in msgs {
			if !item.unread {
				append(&scan, item)
			}
		}
		if len(scan) > 0 {
			status_flash(gtx, scan[:])
			static += ui.last_widget(gtx).size.y + gap
		}
		if prog.unread > 0 {
			// The smallest window leaves the count to the title, for the list.
			if !compact(gtx) {
				if ui.column(gtx, gap = 2, align = .Fill) {
					primer.text(gtx, trf(gtx, .Unread_Folders, int(prog.unread)), weight = .Semibold)
					primer.text(gtx, trf(gtx, .Unread_Totals, int(prog.unread)), color = primer.color(.Fg_Color_Muted))
				}
				static += ui.last_widget(gtx).size.y + gap
			}
			if unread != nil {
				issue_list(gtx, unread, prog, pinned_room(gtx, static, ISSUE_MOST, 96))
			}
		}
	}
	if close {
		m.status_open = false
	}
	if again {
		rescan(gtx, prog)
		m.status_open = false
	}
}

// status_flash is what the scan as a whole has to say, which no folder
// carries, in one flash over the list: in the danger colours when the scan
// failed, else in the attention colours.
@(private)
status_flash :: proc(gtx: ^ui.Ctx, msgs: []Status_Message) {
	danger := false
	for item in msgs {
		danger = danger || item.danger
	}
	pad := ui.Padding{10, 4, 10, 4} if compact(gtx) else ui.Padding{12, 10, 12, 10}
	ui.box(gtx, {fill = primer.color(.Bg_Color_Danger_Muted if danger else .Bg_Color_Attention_Muted), outline = primer.color(.Border_Color_Danger_Muted if danger else .Border_Color_Attention_Muted), stroke = 1, radius = 6, padding = pad})
	ui.row(gtx, gap = 10, align = .Start)
	alert(gtx, primer.color(.Fg_Color_Danger if danger else .Fg_Color_Attention))
	ui.flexible(gtx, 1)
	// In the smallest window the flash is one line, the first message, and
	// all of them are in its tooltip, so that the list keeps its room.
	if compact(gtx) {
		//review:ignore odin-allocator-parameter the frame's allocator is gtx.allocator, as in every proc of this file that builds a frame list
		parts := make([]string, len(msgs), gtx.allocator)
		for item, index in msgs {
			parts[index] = item.text
		}
		line := msgs[0].text
		if len(msgs) > 1 {
			line = strings.concatenate({line, " …"}, gtx.allocator)
		}
		if ui.stack(gtx) {
			primer.truncate(gtx, line, max_width = gtx.constraints.max.x)
			primer.tooltip(gtx, strings.join(parts, "\n", gtx.allocator), ui.last_widget(gtx))
		}
		return
	}
	if ui.column(gtx, gap = 4, align = .Fill) {
		for item in msgs {
			primer.text(gtx, item.text)
			if item.detail != "" && item.detail != item.text {
				primer.text(gtx, item.detail, color = primer.color(.Fg_Color_Muted))
			}
		}
	}
}

// ISSUE_HEAD is the height of a cause's heading in the Issues dialog, and
// ISSUE_ROW the least height of a folder's row: its name over its parent.
ISSUE_HEAD :: f32(28)
ISSUE_ROW :: f32(44)

// ISSUE_MOST is the most the list takes in a window where the dialog floats.
ISSUE_MOST :: f32(440)

// issue_causes is the order the Issues dialog lists the causes in: the errors,
// which a rescan alone does not mend, before the warnings.
@(private, rodata)
issue_causes := [?]query.Unread_Reason{.IO, .Missing, .Too_Long, .Permission, .Changed, .Unknown}

// issue_cause is the cause the folder at index is listed under: Other, which
// no message words, goes with Unknown.
@(private)
issue_cause :: proc(unread: ^query.Unread_Folders_Result, index: int) -> query.Unread_Reason {
	reason := unread.reasons[index] if index < len(unread.reasons) else .Unknown
	return .Unknown if reason == .Other else reason
}

// issue_words is how a cause is said, and whether it is an error: a folder
// gone, too deep or failing to read, where a warning is one the system kept
// out or one that moved under the scan.
@(private)
issue_words :: proc(cause: query.Unread_Reason) -> (key: msg.Msg, danger: bool) {
	switch cause {
	case .IO:
		return .Unread_IO, true
	case .Missing:
		return .Unread_Missing, true
	case .Too_Long:
		return .Unread_Too_Long, true
	case .Permission:
		return .Unread_Permission, false
	case .Changed:
		return .Unread_Changed, false
	case .Other, .Unknown:
	}
	return .Unread_Unknown, false
}

// issue_list is the folders the scan could not read, grouped by cause under a
// heading each, errors first, in one bordered list whose body alone scrolls,
// at most room tall.
@(private)
issue_list :: proc(gtx: ^ui.Ctx, unread: ^query.Unread_Folders_Result, prog: ^query.Progress_Result, room: f32) {
	if ui.stack(gtx) {
		if ui.box(gtx, {padding = {1, 1, 1, 1}}) {
			if ui.sized(gtx, {max = {0, room}}) {
				ui.scroll_box(gtx, fit = true)
				ui.column(gtx, align = .Fill)
				listed := 0
				for cause in issue_causes {
					count := 0
					for index in 0 ..< len(unread.paths) {
						if issue_cause(unread, index) == cause {
							count += 1
						}
					}
					if count == 0 {
						continue
					}
					scope := ui.scope_open(gtx, u64(cause) + 1)
					defer ui.scope_close(&scope)
					if listed > 0 {
						issue_rule(gtx, primer.color(.Border_Color_Default))
					}
					listed += 1
					issue_group(gtx, unread, prog, cause, count)
				}
			}
		}
		issue_frame(gtx, ui.last_widget(gtx).size)
	}
}

// issue_frame is the list's border, drawn over it so that a heading's fill
// keeps inside its round corners: the dialog's own surface masks what would
// show outside them.
@(private)
issue_frame :: proc(gtx: ^ui.Ctx, size: ops.Size, loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	ops.stroke(gtx.scene, ops.Round_Rect{{-1.5, -1.5, size.x + 3, size.y + 3}, 7.5}, primer.color(.Overlay_Bg_Color), {width = 3})
	ops.stroke(gtx.scene, ops.Round_Rect{{0.5, 0.5, size.x - 1, size.y - 1}, 5.5}, primer.color(.Border_Color_Default), {width = 1})
	ui.widget_close(gtx, &p, {size = size})
}

// issue_rule is a line 1px high across the list.
@(private)
issue_rule :: proc(gtx: ^ui.Ctx, fg: ops.Color, loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	width := gtx.constraints.max.x
	ops.fill(gtx.scene, ops.Rect{0, 0, width, 1}, fg)
	ui.widget_close(gtx, &p, {size = {width, 1}})
}

// issue_group is one cause's heading and its folders. The heading is drawn
// after the rows, over them, and stays at the top of the list while its rows
// scroll under it, until the last has gone. On macOS, the refused folders are
// commonly ones the system guards, and how to let the window in shows once
// under their heading, where the window has room for it.
@(private)
issue_group :: proc(gtx: ^ui.Ctx, unread: ^query.Unread_Folders_Result, prog: ^query.Progress_Result, cause: query.Unread_Reason, count: int) {
	key, danger := issue_words(cause)
	words := strings.trim_right(tr(key), ".。")
	if ui.stack(gtx) {
		ui.container_semantics(gtx, {role = .Group, label = fmt.aprintf("%s %d", words, count, allocator = gtx.allocator)})
		if ui.column(gtx, align = .Fill) {
			ui.spacer(gtx, ISSUE_HEAD)
			if cause == .Permission && ODIN_OS == .Darwin && prog.denied && !compact(gtx) {
				if ui.box(gtx, {fill = primer.color(.Bg_Color_Muted), padding = {36, 6, 12, 6}}) {
					primer.text(gtx, trf(gtx, .Unread_Hint, version.PRODUCT), size = .Small, color = primer.color(.Fg_Color_Muted))
				}
				issue_rule(gtx, primer.color(.Border_Color_Muted))
			}
			listed := 0
			for _, index in unread.paths {
				if issue_cause(unread, index) != cause {
					continue
				}
				scope := ui.scope_open(gtx, u64(index) + 1)
				defer ui.scope_close(&scope)
				if listed > 0 {
					issue_rule(gtx, primer.color(.Border_Color_Muted))
				}
				listed += 1
				issue_row(gtx, unread, prog.target, index)
			}
		}
		issue_head(gtx, words, count, danger, ui.last_widget(gtx).size.y - ISSUE_HEAD)
	}
}

// issue_head is a cause's heading: its mark, its words and how many folders it
// holds, on the muted fill, pinned to the top of the list for room as its rows
// scroll.
@(private)
issue_head :: proc(gtx: ^ui.Ctx, words: string, count: int, danger: bool, room: f32) {
	width := gtx.constraints.max.x
	if ui.sized(gtx, {min = {width, ISSUE_HEAD}, max = {width, ISSUE_HEAD}}) {
		ops.sticky_push(gtx.scene, 0, room)
		defer ops.transform_pop(gtx.scene)
		ops.fill(gtx.scene, ops.Rect{0, 0, width, ISSUE_HEAD}, primer.color(.Bg_Color_Muted))
		ops.fill(gtx.scene, ops.Rect{0, ISSUE_HEAD - 1, width, 1}, primer.color(.Border_Color_Muted))
		ui.box(gtx, {padding = {12, 0, 12, 1}})
		ui.row(gtx, gap = 8, align = .Center)
		if danger {
			issue_mark(gtx, .Stop, primer.color(.Fg_Color_Danger), tr(.Status_Error))
		} else {
			issue_mark(gtx, .Alert, primer.color(.Fg_Color_Attention), tr(.Status_Warning))
		}
		primer.truncate(gtx, words, max_width = width - 96, inline = true, size = .Small, weight = .Semibold)
		primer.counter_label(gtx, fmt.aprint(count, allocator = gtx.allocator))
	}
}

// issue_mark is an icon 16px square, named label to assistive technology
// when it says something the words beside it do not.
@(private)
issue_mark :: proc(gtx: ^ui.Ctx, icon: primer.Icon, fg: ops.Color, label := "", loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	side := f32(16)
	primer.icon(gtx, icon, {0, 0}, side, fg)
	if label != "" {
		ops.tag(gtx.scene, p.id, label, {0, 0, side, side})
		ui.semantics(gtx, &p, {role = .Image, label = ui.frame_string(gtx, label)})
	}
	ui.widget_close(gtx, &p, {size = {side, side}})
}

// issue_row is one folder: its name over the folder it is in, cut in the middle
// so that both ends show, and the button that shows it in the file manager.
@(private)
issue_row :: proc(gtx: ^ui.Ctx, unread: ^query.Unread_Folders_Result, root: string, index: int) {
	path := safe(gtx, unread.paths[index])
	name, parent := issue_split(path, safe(gtx, root))
	node := unread.nodes[index] if index < len(unread.nodes) else 0
	if ui.sized(gtx, {min = {0, ISSUE_ROW}}) {
		ui.box(gtx, {padding = {12, 3, 6, 3}})
		ui.row(gtx, gap = 10, align = .Center)
		issue_mark(gtx, .File_Directory_Fill, primer.color(.Fg_Color_Muted))
		ui.flexible(gtx, 1)
		if ui.column(gtx, align = .Fill) {
			width := gtx.constraints.max.x
			primer.truncate(gtx, name, max_width = width, weight = .Semibold)
			small := primer.text_style(.Small)
			primer.truncate(gtx, middle_cut(gtx, parent, small, width), max_width = width, size = .Small, color = primer.color(.Fg_Color_Muted))
		}
		primer.tooltip(gtx, path, ui.last_widget(gtx))
		show := trf(gtx, .Show_In_Files, name)
		if primer.icon_button(gtx, .File_Directory_Symlink, show, .Invisible, .Small, state = .Live if node != 0 else .Disabled) {
			ui.command(gtx, command.Command(command.Locate{entry = {generation = unread.generation, node = node}}))
		}
	}
}

// issue_split is path's last name, and the folder it is in, ending in its
// separator: relative to root, the place scanned, or root itself for a folder
// directly in it.
@(private)
issue_split :: proc(path, root: string) -> (name, parent: string) {
	cut := strings.last_index_any(path, `/\`)
	if cut < 0 {
		return path, ""
	}
	name, parent = path[cut + 1:], path[:cut + 1]
	top := strings.trim_right(root, `/\`)
	if top == "" || !strings.has_prefix(parent, top) || len(parent) <= len(top) + 1 {
		return
	}
	if sep := parent[len(top)]; sep == '/' || sep == '\\' {
		parent = parent[len(top) + 1:]
	}
	return
}

// alert is the status warning mark: a filled alert 12px high, as
// primer.inline_message draws it at small, centred on a line of body text.
@(private)
alert :: proc(gtx: ^ui.Ctx, fg: ops.Color, label := "", detail := "", loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	side := f32(12)
	line := primer.text_style(.Medium).line_height
	primer.icon(gtx, .Alert_Fill, {0, (line - side) / 2}, side, fg)
	if label != "" {
		ops.tag(gtx.scene, p.id, label, {0, 0, side, line})
		ui.semantics(gtx, &p, {role = .Text, label = detail})
	}
	ui.widget_close(gtx, &p, {size = {side, line}})
}

// --- the directory shown -------------------------------------------------------

@(private)
listing :: proc(gtx: ^ui.Ctx, m: ^Model) {
	ui.column(gtx, gap = 8, align = .Fill)
	if ui.inset(gtx, {right = PAD}) {
		// "Charged" is said once, behind the icon, not on every size.
		ui.row(gtx, gap = 4, align = .Center)
		primer.heading(gtx, tr(.Contents), level = 2, variant = .Small)
		primer.icon_button(
			gtx,
			.Info,
			trf(gtx, .About, tr(.Contents_Info_Topic)),
			.Invisible,
			size = .Small,
			description = tr(.Reclaim_Info),
			tooltip_direction = .E,
		)
	}
	r := need_held(
		gtx,
		query.Listing{generation = m.generation, dir = m.dir},
		&m.listing_held,
		query.Listing_Result,
	)
	if r == nil {
		// Within the gutter the rows will keep.
		ui.inset(gtx, {right = PAD})
		ui.column(gtx, gap = 8, align = .Fill)
		for i in 0 ..< 6 {
			primer.skeleton_box(gtx, height = 28, delay = .Short, key = u64(i + 1))
		}
		return
	}

	// The chart's own query, so a row's bar can take its arc's colour.
	rings, _ := ui.need(
		gtx,
		query.Rings{generation = m.generation, dir = m.dir},
		query.Rings_Result,
	)
	if m.colour == .Change {
		note := strings.trim_prefix(change_note(gtx, r.bytes, r.was, r.compared), " · ")
		if note != "" {
			ui.inset(gtx, {right = PAD})
			primer.text(gtx, note, .Small, color = primer.color(.Fg_Color_Muted))
		}
	}

	ui.flexible(gtx, 1)
	if ui.scroll_box(gtx, offset = &m.scroll) {
		// The rows are one Tab stop; Up, Down, Home and End walk them.
		box := ui.inset_open(gtx, {right = PAD})
		defer ui.close(&box)
		ui.focus_scope_open(gtx, ui.claim_id(gtx), rove = .Vertical)
		defer ui.focus_scope_close(gtx)

		if ui.column(gtx, gap = 2, align = .Fill) {
			if len(r.entries) == 0 {
				primer.text(gtx, tr(.Listing_Empty), color = primer.color(.Fg_Color_Muted))
			}
			for e in r.entries {
				if entry(gtx, m, e, r.bytes, r.compared && m.colour == .Change, rings) {
					open(m, e.node)
				}
			}
			if r.more > 0 {
				primer.text(
					gtx,
					trf(gtx, .Listing_More, r.more, human.bytes(r.more_bytes)),
					.Small,
					color = primer.color(.Fg_Color_Muted),
				)
			}
		}
	}
}

// entry is one row of a listing: its name, its share of the directory as a bar,
// and its size. A directory's name opens it, and reports so; a right click on
// any name opens the entry's menu. The name and the bar share what the size
// leaves, 3 to 2, sized from this frame's width: a weighted child before the
// size would take its share from the frame before, so the frame a listing
// lands in would lay the row out wider than the column (ui.flexible).
@(private)
entry :: proc(
	gtx: ^ui.Ctx,
	m: ^Model,
	e: query.Entry,
	total: u64,
	compared: bool,
	rings: ^query.Rings_Result,
) -> (
	opened: bool,
) {
	s := ui.scope_open(gtx, e.node)
	defer ui.scope_close(&s)
	GAP :: 12
	ui.row(gtx, gap = GAP, align = .Center)
	width := ui.offer(gtx).max.x
	// A size limit of 0 is none: an unbounded width leaves the cells natural.
	free := max(width - SIZE_WIDTH - 2 * GAP, 1) if ui.is_finite(width) else 0

	note := marker_note(gtx, e.bytes, e.logical, e.logical_known, e.frees, e.frees_known, e.incomplete)
	name_cell := ui.sized_open(gtx, {min = {free * 3 / 5, 0}, max = {free * 3 / 5, ui.INF}})
	clicked, name := name_button(
		gtx,
		e.name,
		e.directory ? .File_Directory_Fill : .File,
		marked = m.menu_open && m.menu_from == .Contents && m.target.node == e.node,
		note = note,
	)
	ui.close(&name_cell)

	opened = clicked && e.directory
	row_menu(
		gtx,
		m,
		.Contents,
		name,
		{
			node = e.node,
			name = e.name,
			directory = e.directory,
			path = crumb_path(gtx, m.trail[:], e.name) if len(m.trail) > 0 else "",
			bytes = e.bytes,
		},
	)
	if ui.widget_state(gtx, name.id).hovered {
		m.row_hover_next = hover_of(e.node)
	}
	share := total > 0 ? 100 * f32(f64(e.bytes) / f64(total)) : 0
	// The bar is the colour the chart draws the entry in, when it draws it.
	tint: ops.Color
	if rings != nil {
		if i := arc_of(rings, e.node); i >= 0 {
			tint = fill_of(m, rings, i, false, false)
		}
	}
	if ui.sized(gtx, {min = {free * 2 / 5, 0}, max = {free * 2 / 5, ui.INF}}) {
		primer.progress_bar(
			gtx,
			share,
			bg = e.directory ? .Bg_Color_Accent_Emphasis : .Bg_Color_Neutral_Emphasis,
			label = trf(gtx, .Share_Of, safe(gtx, e.name)),
			tint = tint,
		)
	}
	if ui.sized(gtx, {min = {SIZE_WIDTH, 0}, max = {SIZE_WIDTH, ui.INF}}) {
		if ui.column(gtx, align = .End) {
			if ui.row(gtx, gap = 4, align = .Center) {
				primer.text(gtx, human.bytes(e.bytes), .Small)
				if size_marker(gtx, e.name, note, e.incomplete) {
					m.status_open = true
				}
			}
			if m.colour == .Change {
				// A line every row keeps, said or not, so the rows are one height.
				d := delta_text(e.bytes, e.was, compared, gtx.allocator)
				primer.text(gtx, d if d != "" else "\u00A0", .Small, color = primer.color(.Fg_Color_Muted))
			}
		}
	}
	return
}

// --- the largest files anywhere ------------------------------------------------

@(private)
largest :: proc(gtx: ^ui.Ctx, m: ^Model) {
	ui.column(gtx, gap = 8, align = .Fill)
	if ui.inset(gtx, {right = PAD}) {
		// Of the whole scan, whichever folder the chart shows; the title says so.
		prog, _ := ui.need(gtx, query.Progress{}, query.Progress_Result)
		root := base_name(human.shown(prog.target)) if prog != nil else ""
		primer.heading(gtx, trf(gtx, .Largest_Files, root), level = 2, variant = .Small)
	}
	r, _ := ui.need(gtx, query.Largest{generation = m.generation}, query.Largest_Result)
	if r == nil {
		return
	}
	if len(r.files) == 0 {
		if ui.inset(gtx, {right = PAD}) {
			primer.text(gtx, tr(.Largest_None), .Small, color = primer.color(.Fg_Color_Muted))
		}
		return
	}
	ui.flexible(gtx, 1)
	if ui.scroll_box(gtx, offset = &m.side) {
		// The rows are one Tab stop; Up, Down, Home and End walk them.
		box := ui.inset_open(gtx, {right = PAD})
		defer ui.close(&box)
		ui.focus_scope_open(gtx, ui.claim_id(gtx), rove = .Vertical)
		defer ui.focus_scope_close(gtx)

		if ui.column(gtx, gap = 10, align = .Fill) {
			for f in r.files {
				s := ui.scope_open(gtx, f.node)
				defer ui.scope_close(&s)
				if ui.column(gtx, gap = 2, align = .Fill) {
					// The name opens the directory holding the file.
					note := marker_note(gtx, f.bytes, f.logical, f.logical_known, f.frees, f.frees_known)
					clicked, name := name_button(
						gtx,
						base_name(f.path),
						.File,
						marked = m.menu_open && m.menu_from == .Largest && m.target.node == f.node,
						note = note,
					)
					if clicked {
						open(m, f.parent)
					}
					row_menu(
						gtx,
						m,
						.Largest,
						name,
						{node = f.node, name = base_name(f.path), path = f.path, bytes = f.bytes},
					)
					if ui.widget_state(gtx, name.id).hovered {
						m.row_hover_next = hover_of(f.node, f.within)
					}
					// The path starts under the icon, where the name's button
					// starts its contents, not at the button's edge.
					ui.inset(gtx, {left = tok.CONTROL_SMALL_PADDING_INLINE_CONDENSED})
					file_line(gtx, m, f, r.compared && m.colour == .Change, note)
				}
			}
		}
	}
}

/*
file_line is a largest file's line under its name: its path, then its size and
notes. The sizes are recorded first and the path takes the width they leave, so
the line fits on the frame it lands in, where a weighted path before them would
take its share from the frame before (ui.flexible). Sizes that would leave the
path less than half the line go on lines of their own under it, wrapping.
*/
@(private)
file_line :: proc(gtx: ^ui.Ctx, m: ^Model, f: query.File, compared: bool, note: string) {
	GAP :: 8
	width := ui.offer(gtx).max.x
	finite := ui.is_finite(width)
	rec := ui.record_open(gtx, {max = {width if finite else ui.INF, ui.INF}})
	if ui.wrap(gtx, gap = GAP, line_gap = 0, align = .Center) {
		primer.text(gtx, human.bytes(f.bytes), .Small)
		size_marker(gtx, base_name(f.path), note)
		if m.colour == .Change {
			if d := delta_text(f.bytes, f.was, compared, gtx.allocator); d != "" {
				primer.text(gtx, d, .Small, color = primer.color(.Fg_Color_Muted))
			}
		}
	}
	sizes, dims := ui.record_close(&rec)

	if !finite || dims.size.x + GAP <= width / 2 {
		ui.row(gtx, gap = GAP, align = .Center)
		// A size limit of 0 is none, so an unbounded width leaves the path natural.
		path := width - dims.size.x - GAP if finite else 0
		if ui.sized(gtx, {min = {path, 0}, max = {path, ui.INF}}) {
			file_path(gtx, f.path)
		}
		place_recording(gtx, sizes, dims)
	} else {
		ui.column(gtx, align = .Fill)
		file_path(gtx, f.path)
		place_recording(gtx, sizes, dims)
	}
}

// file_path is a largest file's path, cut to its width, the raw path in its tip.
@(private)
file_path :: proc(gtx: ^ui.Ctx, path: string) {
	stack := ui.stack_open(gtx)
	defer ui.close(&stack)

	primer.truncate(
		gtx,
		safe(gtx, path),
		title = raw_tip_text(gtx, path),
		max_width = ui.INF,
		size = .Small,
		color = primer.color(.Fg_Color_Muted),
	)
	show_raw_tip(gtx, path, ui.last_widget(gtx))
}

// --- small parts ---------------------------------------------------------------

// place_recording is a widget the size of a recorded run (ui.record_open) that
// draws it.
@(private)
place_recording :: proc(gtx: ^ui.Ctx, run: ops.Macro_Id, dims: ui.Dims, loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	ops.call(gtx.scene, run)
	ui.widget_close(gtx, &p, dims)
}

// TITLE is the window's name in the toolbar: Primer's semibold title face at 24px,
// between its medium (20px) and large (32px) steps, a brand rather than a page
// heading.
TITLE :: tok.Type_Style {
	weight      = tok.BASE_TEXT_WEIGHT_SEMIBOLD,
	size        = 24,
	line_height = 32,
}

// window_title is the window's name for a scan of path: on macOS the folder's
// own name alone, as a Finder window carries its folder's and a TextEdit window
// its file's; elsewhere the name and then the product, as Notepad and Explorer
// title theirs. The taskbar and Alt-Tab show it; the toolbar keeps the product.
window_title :: proc(path: string, allocator := context.temp_allocator) -> string {
	name := filepath.base(path)
	when ODIN_OS == .Darwin {
		return strings.clone(name, allocator)
	} else {
		return strings.concatenate({name, " — ", version.PRODUCT}, allocator)
	}
}

// name_window names the window after the place scanned, as each scan starts.
@(private)
name_window :: proc(gtx: ^ui.Ctx, m: ^Model, prog: ^query.Progress_Result) {
	if prog == nil || prog.target == "" || prog.target == m.titled {
		return
	}
	delete(m.titled)
	m.titled = strings.clone(prog.target)
	ui.set_window_title(gtx, window_title(human.shown(prog.target)))
}

// title is s set in TITLE, read as the window's one first-level heading.
@(private)
title :: proc(gtx: ^ui.Ctx, s: string, loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	para := design.layout_style(gtx, s, TITLE, primer.font_for(gtx, TITLE.weight))
	design.draw_paragraph(gtx, para, {0, 0}, primer.color(.Fg_Color_Default))
	ops.tag(gtx.scene, p.id, s)
	ui.semantics(gtx, &p, {role = .Heading, level = 1, label = s})
	ui.widget_close(gtx, &p, {size = {para.width, para.height}})
}

/*
need_held asks for q, a directory's rings or listing, and returns its answer; until
that lands, it asks again for held, the last such query that had one in this scan,
and returns that answer instead, so opening a directory shows what was there until
what is there now arrives rather than nothing for the frames between. A query is
held once it is answered. nil only before anything in this scan has been.
*/
@(private)
need_held :: proc(gtx: ^ui.Ctx, q: $Q, held: ^Q, $R: typeid) -> ^R {
	answered :: proc(r: ^R, generation: u32) -> bool {
		return r != nil && r.generation == generation && len(r.crumbs) > 0
	}
	if r, _ := ui.need(gtx, q, R); answered(r, q.generation) {
		held^ = q
		return r
	}
	if held.generation != q.generation || held^ == q {
		return nil
	}
	if r, _ := ui.need(gtx, held^, R); answered(r, q.generation) {
		return r
	}
	return nil
}

// size_note is what a charged size leaves out: the length, and what deleting
// the entry frees, as sentences, or "" when there is nothing to caveat. A frees
// quantity is said only when it is exact and differs from the charge. Unknown
// is a phrase, and only when a known length differs.
@(private)
size_note :: proc(
	gtx: ^ui.Ctx,
	charged, logical: u64,
	logical_known: bool,
	frees: u64,
	frees_known: bool,
) -> string {
	parts: [2]string
	n := 0
	if logical_known && logical != charged {
		parts[n] = trf(gtx, .Listing_Length, human.bytes(logical))
		n += 1
	}
	if frees_known && frees != charged {
		parts[n] = trf(gtx, .Deleting_Frees, human.bytes(frees))
		n += 1
	} else if !frees_known && logical_known && logical != charged {
		parts[n] = tr(.Deleting_Unknown)
		n += 1
	}
	return strings.join(parts[:n], " ", gtx.allocator)
}

// SIZE_MARKER is the marker's side: an info glyph, muted, beside a size.
SIZE_MARKER :: f32(12)

// MARKER_TAG leads the tag a marker's box answers to, ahead of its row's name.
MARKER_TAG :: "size marker: "

// MARKER_HIT is the marker's reach: a 24px box about its glyph, the size of the
// toolbar's small icon buttons.
MARKER_HIT :: f32(24)

// marker_note is the note a row's size marker carries: its size_note, behind
// the incomplete flag's own sentence when the entry is incomplete. "" for a size
// with nothing to caveat.
@(private)
marker_note :: proc(
	gtx: ^ui.Ctx,
	charged, logical: u64,
	logical_known: bool,
	frees: u64,
	frees_known: bool,
	incomplete := false,
) -> string {
	note := size_note(gtx, charged, logical, logical_known, frees, frees_known)
	if incomplete {
		note = strings.trim_space(strings.concatenate({tr(.Entry_Incomplete), " ", note}, gtx.allocator))
	}
	return note
}

// size_marker explains size caveats on hover. Incomplete entries use a warning
// button that opens Issues; ordinary info markers add no keyboard stop because
// the row's name already carries their note as its accessible description.
// A size with no note keeps the marker's room empty.
@(private)
size_marker :: proc(gtx: ^ui.Ctx, row, note: string, incomplete := false) -> bool {
	if note == "" {
		// Its room stays, so the sizes of a column end where one another do.
		gap := ui.widget_open(gtx)
		ui.widget_close(gtx, &gap, {size = {MARKER_HIT, MARKER_HIT}})
		return false
	}

	// The tooltip watches a box in the space it is called in: a stack puts it
	// over the glyph, not at the row's start.
	st := ui.stack_open(gtx)
	defer ui.close(&st)

	// Reserve the full hover target so its background stays clear of the size.
	p := ui.widget_open(gtx)
	off := (MARKER_HIT - SIZE_MARKER) / 2
	box := ops.Rect{0, 0, MARKER_HIT, MARKER_HIT}
	c := design.control(gtx, p.id, box, .Live)
	if c.hovered || c.pressed {
		ops.fill(gtx.scene, ops.Round_Rect{box, 6}, primer.color(.Button_Invisible_Bg_Color_Hover))
	}
	if incomplete {
		primer.icon(gtx, .Alert_Fill, {off, off}, SIZE_MARKER, primer.color(.Fg_Color_Attention))
	} else {
		primer.icon(gtx, .Info, {off, off}, SIZE_MARKER, primer.color(.Fg_Color_Muted))
	}
	design.listen(gtx, c.st, p.id, box, design.CLICK_KINDS, .Pointer if incomplete else .Default, no_tab = !incomplete)
	if incomplete {
		design.paint_focus_visible_ring(gtx, c, box, design.corners_all(6), primer.focus_outline())
		ui.semantics(gtx, &p, {role = .Button, label = tr(.Status_Warnings), description = note})
	}
	ops.tag(gtx.scene, p.id, ui.frame_string(gtx, strings.concatenate({MARKER_TAG, row}, gtx.allocator)), box)
	ui.widget_close(gtx, &p, {size = {MARKER_HIT, MARKER_HIT}})
	primer.tooltip(gtx, note, {p.id, {MARKER_HIT, MARKER_HIT}})
	return incomplete && c.clicked
}

// NO_NODE names no node.
NO_NODE :: max(u32)

// Hover is a hovered row's entry, then the directories it lies in, nearest first,
// so the chart can light the nearest of them it draws when it does not draw the
// entry itself: a largest file is often deeper or smaller than any arc.
Hover :: struct {
	nodes: [65]u32,
	n:     int,
}

hover_of :: proc(node: u32, within: []u32 = nil) -> (h: Hover) {
	h.nodes[0], h.n = node, 1
	for up in within {
		if h.n == len(h.nodes) {
			break
		}
		h.nodes[h.n] = up
		h.n += 1
	}
	return
}

// lit_by_row is the arc the hovered row stands for in r: its entry's, else the
// nearest directory's it lies in that r draws, or -1. The directory at the
// centre has no arc, so a file outside what is drawn lights nothing.
lit_by_row :: proc(r: ^query.Rings_Result, h: Hover) -> int {
	h := h
	for node in h.nodes[:h.n] {
		if i := arc_of(r, node); i >= 0 {
			return i
		}
	}
	return -1
}

// arc_of is the index of the arc for node in r, or -1.
@(private)
arc_of :: proc(r: ^query.Rings_Result, node: u32) -> int {
	if node == NO_NODE {
		return -1
	}
	for a, i in r.arcs {
		if a.node == node {
			return i
		}
	}
	return -1
}

// NAME_FADE is how far a name too long for its cell fades out before its end.
NAME_FADE :: f32(32)

/*
name_button is a list row's name: an invisible button as wide as it is offered,
clipped there, with its last NAME_FADE points fading into the background so a long
name trails off rather than running under what sits beside it. It returns the
button, for a menu anchored to it.
*/
@(private)
name_button :: proc(
	gtx: ^ui.Ctx,
	label: string,
	ic: primer.Icon,
	//review:ignore odin-allocator-parameter the frame's allocator is gtx.allocator, as in every proc of this file that builds a frame string
	marked := false,
	note := "",
	loc := #caller_location,
) -> (
	clicked: bool,
	button: ui.Last_Widget,
) {
	clip := ui.clip_box_open(gtx, loc = loc)
	width := gtx.constraints.max.x
	stack := ui.stack_open(gtx)
	shown := safe(gtx, label)
	// Only a name the button cuts fades and says the whole in a tooltip: one that
	// fits has nothing to trail off, and its tooltip would only cover the next row.
	natural := primer.button_width(text_width(gtx, shown, .Small, .Medium), .Small, ic)
	cut := ui.is_finite(width) && natural > width
	clicked = primer.button(
		gtx,
		shown,
		.Invisible,
		.Small,
		leading = ic,
		align = .Start,
		block = true,
		description = note,
	)
	button = ui.last_widget(gtx)
	if marked {
		// The row a context menu is open for stays as if hovered.
		ops.fill(
			gtx.scene,
			ops.Round_Rect{{0, 0, button.size.x, button.size.y}, 6},
			primer.color(.Button_Invisible_Bg_Color_Hover),
		)
	}
	// A name drawn as a picture of itself has its raw bytes there too, fitting or no.
	if cut || shown != label {
		show_raw_tip(gtx, label, button)
	}
	if cut && width > NAME_FADE {
		// Into the row's own colour, so a hovered row's fill runs to its end.
		bg := primer.color(.Bg_Color_Default)
		if marked || ui.widget_state(gtx, button.id).hovered {
			bg = over(bg, primer.color(.Button_Invisible_Bg_Color_Hover))
		}
		clear := bg
		clear[3] = 0
		stops := make([]ops.Gradient_Stop, 2, gtx.allocator)
		stops[0], stops[1] = {0, clear}, {1, bg}
		edge := ops.Rect{width - NAME_FADE, 0, NAME_FADE, button.size.y}
		ops.fill(gtx.scene, edge, ops.Linear_Gradient{{edge.x, 0}, {width, 0}, stops})
	}
	ui.close(&stack)
	ui.clip_box_close(&clip)
	return
}

// over is top laid over the opaque colour under, as the window shows them.
@(private)
over :: proc(under, top: ops.Color) -> ops.Color {
	a := f32(top[3]) / 255
	out := under
	for i in 0 ..< 3 {
		out[i] = u8(f32(under[i]) * (1 - a) + f32(top[i]) * a + 0.5)
	}
	return out
}

// LOGO is the mark's size in the toolbar, about the heading's cap height
// and a half.
LOGO :: 34

// logo is leita's mark, the found cell, in the scheme's ink, its find in sea.
@(private)
logo :: proc(gtx: ^ui.Ctx, loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	mark.draw(gtx, {0, 0}, LOGO, primer.color(.Fg_Color_Default), mark.SEA)
	ui.widget_close(gtx, &p, {size = {LOGO, LOGO}})
}

/*
safe is name as the window draws it: a line break, an escape or a bidi override
in it, which a disk allows in a name, is a picture of itself (human.shown), so a
name cannot split a dialog, a row or a menu, or make the text around it read
differently. A bounded tooltip exposes the original bytes separately. What is
sent to the host, and what a field edits to be sent, is the real name.
*/
@(private)
safe :: proc(gtx: ^ui.Ctx, name: string) -> string {
	return human.shown(name, gtx.allocator)
}

// Raw names stay inside a tooltip, capped at 128 runes and four explicit lines.
// An ellipsis marks a shortened preview, including pathological disk names.
@(private)
raw_tip_text :: proc(gtx: ^ui.Ctx, name: string) -> string {
	count, lines := 0, 1
	for r, i in name {
		line_break := r == '\n' || r == '\r' || r == '\u0085' || r == '\u2028' || r == '\u2029'
		if count == 128 || (line_break && lines == 4) {
			return strings.concatenate({name[:i], "…"}, gtx.allocator)
		}
		count += 1
		if line_break {
			lines += 1
		}
	}
	return name
}

@(private)
show_raw_tip :: proc(gtx: ^ui.Ctx, name: string, anchor: ui.Last_Widget) {
	primer.tooltip(gtx, raw_tip_text(gtx, name), anchor)
}

// show_pointer_tip is the raw name of the entry a chart's pointer is over, for a
// name the window draws as a picture of itself (safe), since the chart's own
// header names every other. It stands by the pointer, 12px below it, not at the
// chart's edge. It is run every frame, empty when there is nothing to say: the
// tooltip hears the pointer enter the chart only on frames that run it.
@(private)
show_pointer_tip :: proc(gtx: ^ui.Ctx, name: string, anchor: ui.Last_Widget, pointer: ops.Point) {
	text := ""
	if name != "" && safe(gtx, name) != name {
		text = raw_tip_text(gtx, name)
	}
	near := ops.Rect{pointer.x - 6, pointer.y, 12, 12}
	primer.tooltip(gtx, text, anchor, near = near)
}

@(private)
base_name :: proc(path: string) -> string {
	i := strings.last_index_any(path, `/\`)
	return path[i + 1:] if i >= 0 && i < len(path) - 1 else path
}
