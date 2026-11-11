package leita_view

import "core:fmt"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/primer"
import "jm:ui/render"

import "../msg"
import "../query"
import "../../version"

// Every modal dialog covers the window when it is narrower than the narrow
// breakpoint, as Licence does, and none does at or past it.

@(private)
Dialog_Case :: struct {
	name:  string, // the dialog's title: its tag
	open:  proc(m: ^Model),
	title: proc() -> string,
}

@(private)
Narrow_Rig :: struct {
	m:       Model,
	h:       render.Headless,
	actions: []query.Action,
}

@(private)
narrow_rig_open :: proc(r: ^Narrow_Rig, size: ops.Size) {
	model_init(&r.m, "/top")
	r.m.settings_read = true
	r.m.generation = 1
	r.m.mode = .Reclaim
	r.m.theme = .Light
	r.m.record_now = noon_of(1_800_000_000)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(&r.h, view, &r.m, size, fonts)
	p := &r.h.p
	ui.probe_deliver(p, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "/top"})
	items := make([]query.Candidate, 12, context.temp_allocator)
	for &it, i in items {
		it = {node = u32(i + 1), path = fmt.tprintf("/top/g1/project%d/node_modules", i), bytes = 4096}
	}
	groups := []query.Reclaim_Group {
		{name = "Dependencies", reason = "Installed again.", gist = "Rebuilds itself", items = items, bytes = 12 * 4096},
	}
	ui.probe_deliver(
		p,
		query.Reclaim{generation = 1, dir = query.ROOT},
		query.Reclaim_Result{generation = 1, ready = true, groups = groups, bytes = 12 * 4096},
	)
	actions := make([]query.Action, 40, context.temp_allocator)
	for &a, i in actions {
		a = {taken = r.m.record_now - i64(i) * 3600, path = fmt.tprintf("/top/p%d", i), bytes = u64(i + 1)}
	}
	r.actions = actions
	ui.probe_deliver(p, query.Licence{}, query.Licence_Result{licensed = true, unlocked = true, tier = "Pro"})
	ui.probe_advance(p, 10, 1.0 / 60)
}

@(private)
narrow_rig_close :: proc(r: ^Narrow_Rig) {
	render.headless_destroy(&r.h)
	model_destroy(&r.m)
}

@(private)
dialog_cases := [?]Dialog_Case {
	{"Licence", proc(m: ^Model) {licence_show(m)}, proc() -> string {return tr(.Licence)}},
	{"About", proc(m: ^Model) {m.about_open = true}, proc() -> string {return msg.trf(current(), .About, version.PRODUCT)}},
	{"Updates", proc(m: ^Model) {m.updates_open = true}, proc() -> string {return tr(.Updates)}},
	{"Notices", proc(m: ^Model) {m.notices_open = true}, proc() -> string {return tr(.Notices)}},
	{"Export", proc(m: ^Model) {m.export_open = true}, proc() -> string {return tr(.Export_Report)}},
	{
		"Rename",
		proc(m: ^Model) {
			aim(m, {node = 5, name = "node_modules", directory = true, path = "/top/web/node_modules", bytes = 1_800_000_000})
			m.rename_open = true
		},
		proc() -> string {return tr(.Rename)},
	},
	{
		"Trash",
		proc(m: ^Model) {
			aim(m, {node = 5, name = "node_modules", directory = true, path = "/top/web/node_modules", bytes = 1_800_000_000})
			m.trash_open = true
		},
		proc() -> string {return msg.trf(current(), .Trash_Title, "node_modules")},
	},
	{"Activity", proc(m: ^Model) {m.record_open = true}, proc() -> string {return tr(.Activity)}},
	{"Monitoring", proc(m: ^Model) {m.monitor_open = true}, proc() -> string {return tr(.Monitoring)}},
	{"Delete", proc(m: ^Model) {m.clean_open = true}, proc() -> string {return msg.trf(current(), .Delete_Title, 12)}},
}

@(private)
dialog_bounds :: proc(r: ^Narrow_Rig, c: Dialog_Case) -> ops.Rect {
	c.open(&r.m)
	ui.probe_advance(&r.h.p, 2, 1.0 / 60)
	// The host answers a need once the window has asked.
	ui.probe_deliver(&r.h.p, query.Record{}, query.Record_Result{kept = true, actions = r.actions})
	ui.probe_deliver(&r.h.p, query.Monitor{}, query.Monitor_Result{on = false, scheduler = "systemd"})
	ui.probe_advance(&r.h.p, 20, 1.0 / 60)
	return ui.probe_bounds(&r.h.p, c.title())
}

@(test)
every_dialog_covers_a_narrow_window :: proc(t: ^testing.T) {
	for size in ([]ops.Size{{primer.NARROW_WIDTH - 1, 600}, {480, 360}}) {
		for c in dialog_cases {
			r: Narrow_Rig
			narrow_rig_open(&r, size)
			defer narrow_rig_close(&r)
			b := dialog_bounds(&r, c)
			testing.expectf(t, b == ops.Rect{0, 0, size.x, size.y}, "%s in %v is %v", c.name, size, b)
		}
	}
}

@(test)
no_dialog_covers_a_window_as_wide_as_the_breakpoint :: proc(t: ^testing.T) {
	for c in dialog_cases {
		r: Narrow_Rig
		narrow_rig_open(&r, {primer.NARROW_WIDTH, 800})
		defer narrow_rig_close(&r)
		b := dialog_bounds(&r, c)
		testing.expectf(t, b.w > 0 && b.w < primer.NARROW_WIDTH, "%s is %v", c.name, b)
	}
}

// Activity covering the window is not held to the eight rows of the one that
// floats: its list takes the height there is, and keeps off the footer.
@(test)
activity_fills_a_narrow_window_with_rows :: proc(t: ^testing.T) {
	r: Narrow_Rig
	narrow_rig_open(&r, {primer.NARROW_WIDTH - 1, 700})
	defer narrow_rig_close(&r)

	p := &r.h.p
	dialog_bounds(&r, dialog_cases[7])
	drawn := 0
	for i in 0 ..< 40 {
		if ui.probe_tagged(p, fmt.tprintf("/top/p%d", i)) {
			drawn += 1
		}
	}
	testing.expectf(t, drawn > 8, "%d rows are drawn", drawn)
	foot := f32(700 - 64) // the footer: 64px at the window's foot
	for i in 0 ..< 40 {
		if b := ui.probe_bounds(p, fmt.tprintf("/top/p%d", i)); b.h > 0 {
			testing.expectf(t, b.y + b.h <= foot, "/top/p%d is over the footer: %v", i, b)
		}
	}
}
