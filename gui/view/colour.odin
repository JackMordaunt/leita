package leita_view

import "jm:ui"
import "jm:ui/design"
import "jm:ui/ops"
import "jm:ui/primer"
import tok "jm:ui/primer/tokens"

import "../../kinds"
import "../msg"
import "../query"

/*
What the colour of an arc or a box says. Which layout draws the directory is the
mode; what the colours mean is chosen apart from it, so each way of colouring
works in each layout.

By folder, every entry of the first ring keeps a hue and everything under it is
that hue, lighter each level: where the space went. By type, a file is coloured by
what it is, from its name, and everything under a build or cache directory by
that: what kind of thing the space went on, and how much of it is safe to clear.
Directories are left neutral by type, so the files they hold stand out. By change,
an entry is coloured by how it has grown or shrunk since the snapshot compared
with (query.History): where the space went lately.
*/

Colouring :: enum u8 {
	Folder,
	Type,
	Change,
}

// Kind is what an entry is, for colouring by type (package kinds).
Kind :: kinds.Kind

// KIND_NAMES are the kinds as a person reads them, a word each.
KIND_NAMES := [Kind]msg.Msg {
	.Folder     = .Kind_Folder,
	.Multimedia = .Kind_Multimedia,
	.Image      = .Kind_Image,
	.Archive    = .Kind_Archive,
	.Document   = .Kind_Document,
	.Text       = .Kind_Text,
	.Binary     = .Kind_Binary,
	.Cache      = .Kind_Cache,
	.Other      = .Kind_Other,
}

// kind_of is what a file is, by its name's extension, or what a directory is, by
// its name.
kind_of :: kinds.of

/*
KIND_COLOURS are the kinds' colours: seven, every pair of which can be told apart
wherever they meet, as a treemap or a sunburst puts any two side by side. Each is
used as it is, never lightened, which would undo the separation.

They were checked with the dataviz skill's validator over all pairs, on Primer's
white and its dark ground, where it reported normal-vision ΔE at least 15.1,
protan and deutan ΔE at least 8.2 (OKLab ×100), and contrast at least 3:1 on
white but 2.96:1 for the berry on dark, which the legend and labels relieve:

	node validate_palette.js "#984260,#5b6c00,#2e64a6,#b07a20,#249c74,#bb76b5,#4693f1" \
		--mode light --surface "#ffffff" --pairs all
	node validate_palette.js "#984260,#5b6c00,#2e64a6,#b07a20,#249c74,#bb76b5,#4693f1" \
		--mode dark --surface "#0d1117" --pairs all

Run it again after any change here; the_kinds_colours_stay_apart checks the
normal-vision floor alone. The seven came from a max-clique search over colours
generated in both lightness bands, which found no eighth to add, so the kinds are
seven and what is not a kind is grey.
*/
@(rodata)
KIND_COLOURS := [Kind]ops.Color {
	.Folder     = {},
	.Multimedia = {0xbb, 0x76, 0xb5, 255}, // orchid
	.Image      = {0x24, 0x9c, 0x74, 255}, // green
	.Archive    = {0x98, 0x42, 0x60, 255}, // berry
	.Document   = {0x46, 0x93, 0xf1, 255}, // light blue
	.Text       = {0x2e, 0x64, 0xa6, 255}, // blue
	.Binary     = {0x5b, 0x6c, 0x00, 255}, // olive
	.Cache      = {0xb0, 0x7a, 0x20, 255}, // ochre
	.Other      = {},
}

// kind_colour is a kind's colour; what is not a kind of content is a grey set
// on the page's ground, far lighter (or darker) than any of the seven.
kind_colour :: proc(kind: Kind) -> ops.Color {
	if kind == .Folder || kind == .Other {
		// Neutral muted is translucent; set it on the page's ground.
		return mix(primer.color(.Fg_Color_Muted), primer.color(.Bg_Color_Default), 0.7)
	}
	return KIND_COLOURS[kind]
}

// kind_in is what the arc at stands for is, by type: Cache if it or a
// directory it lies in is a build or cache directory, else its own kind.
kind_in :: proc(r: ^query.Rings_Result, at: int) -> Kind {
	for up := at; up >= 0; up = int(r.arcs[up].up) {
		a := r.arcs[up]
		if a.directory && kind_of(a.name, true) == .Cache {
			return .Cache
		}
	}
	a := r.arcs[at]
	return kind_of(a.name, a.directory)
}

/*
fill_of is the colour of the arc at, by the colouring chosen. framed is for a
layout in which a directory is the frame its contents sit in, the treemap, which
lightens it so its contents stand out.

A lit entry is its own colour taken toward the ink, darker on a light ground and
lighter on a dark one, whatever its colour was: an arc of the first ring is drawn
at its hue's full strength, so a lit colour that was only that would not show.
*/
@(private)
fill_of :: proc(m: ^Model, r: ^query.Rings_Result, at: int, lit, framed: bool) -> ops.Color {
	lit := lit
	a := r.arcs[at]
	bg := primer.color(.Bg_Color_Default)
	fill: ops.Color
	switch m.colour {
	case .Folder:
		fill = primer.color(BRANCHES[int(a.branch) % len(BRANCHES)])
		fade := FADE * f32(a.depth - 1) + (a.directory ? (framed ? 0.45 : 0) : FILE_FADE)
		fill = mix(fill, bg, min(fade, 0.85))
	case .Change:
		fill = change_colour(change_of(a.bytes, a.was, r.compared))
		if framed && a.directory {
			fill = mix(fill, bg, 0.45)
		}
	case .Type:
		// The seven are used as they are; a framed directory alone is lightened.
		// While chips are on, only their kinds keep their colour; a hovered chip
		// lights its kind.
		kind := kind_in(r, at)
		fill = kind_colour(.Other if m.kinds_on != {} && kind not_in m.kinds_on else kind)
		if framed && a.directory {
			fill = mix(fill, bg, 0.45)
		}
		if k, ok := m.kind_hover.?; ok && k == kind {
			lit = true
		}
	}
	if lit {
		fill = mix(fill, primer.color(.Fg_Color_Default), LIT)
	}
	return fill
}

// LIT is how far a lit entry's colour goes toward the ink.
LIT :: f32(0.3)

// LEGEND_DOT is a legend swatch's diameter, LEGEND_GAP the space between two
// chips, LEGEND_INSET the space between a chip's swatch and its name, and
// LEGEND_LINE_GAP the space between two lines of chips.
LEGEND_DOT      :: f32(8)
LEGEND_GAP      :: f32(10)
LEGEND_INSET    :: f32(4)
LEGEND_LINE_GAP :: f32(2)

// legend_shown is whether a kind has a chip: the kinds of content, not a plain
// folder or what is none of them.
@(private)
legend_shown :: proc(kind: Kind) -> bool {
	return kind != .Folder && kind != .Other
}

// legend_line_count is how many lines the legend takes across width, wrapped as
// it wraps them: the more of the kinds' chips and the change scale, so the row is
// as tall in every colouring.
@(private)
legend_line_count :: proc(gtx: ^ui.Ctx, width: f32) -> int {
	if !ui.is_finite(width) {
		return 1
	}
	st := primer.text_style(.Small)
	font := primer.font_for(gtx, st.weight)
	text :: proc(gtx: ^ui.Ctx, s: string, st: tok.Type_Style, font: ops.Font_Id) -> f32 {
		return design.layout_style(gtx, s, st, font).width
	}
	chips := make([dynamic]f32, gtx.allocator)
	for kind in Kind {
		if legend_shown(kind) {
			append(
				&chips,
				2 * CHIP_PAD +
				LEGEND_DOT +
				LEGEND_INSET +
				text(gtx, tr(KIND_NAMES[kind]), st, font),
			)
		}
	}
	// The grey of folders and the rest, which is no chip, a swatch with its name.
	append(
		&chips,
		2 * CHIP_PAD + LEGEND_DOT + LEGEND_INSET + text(gtx, tr(.Kind_Folders_Other), st, font),
	)
	// The longest the pill can say, then the scale.
	changes := make([dynamic]f32, gtx.allocator)
	longest := trf(gtx, .Since, date_text(30, .September, "23:59", .Date_Time, gtx.allocator))
	append(&changes, 2 * CHIP_PAD + text(gtx, longest, st, font) + LEGEND_INSET + st.line_height)
	for c in Change {
		append(&changes, LEGEND_DOT + LEGEND_INSET + text(gtx, tr(CHANGE_NAMES[c]), st, font))
	}
	return max(lines_of(chips[:], width), lines_of(changes[:], width))
}

// lines_of is how many lines items of widths take wrapped across width.
@(private)
lines_of :: proc(widths: []f32, width: f32) -> int {
	lines, x := 1, f32(0)
	for w in widths {
		switch {
		case x == 0:
			x = w
		case x + LEGEND_GAP + w > width - 1:
			lines += 1
			x = w
		case:
			x += LEGEND_GAP + w
		}
	}
	return lines
}

/*
legend_row shows the interactive type chips or the change scale. Folder
colouring leaves the row empty: that is the chart room the type chips take,
and the saved-scan cue sits in the status line instead. This row does not say
what changed: deltas and the Since menu are the change scale's.
*/
@(private)
legend_row :: proc(gtx: ^ui.Ctx, m: ^Model) {
	// The chips say again each frame which is under the pointer.
	m.kind_hover = nil
	if m.colour == .Folder {
		return
	}
	lines := legend_line_count(gtx, gtx.constraints.max.x)
	line := primer.text_style(.Small).line_height
	height := f32(lines) * line + f32(lines - 1) * LEGEND_LINE_GAP
	ui.sized(gtx, {min = {0, height}, max = {ui.INF, height}})
	switch m.colour {
	case .Type:
		legend(gtx, m)
	case .Folder:

	case .Change:
		change_legend(gtx, m)
	}
}

// baseline_cue is the status line's note for a finished folder-coloured scan:
// that it was saved, that an earlier one is kept, or why Change was refused.
// Empty while a scan is still running. A snapshot that is listed but did not
// load is not described as no earlier scan.
@(private)
baseline_cue :: proc(gtx: ^ui.Ctx, m: ^Model) -> string {
	if m.colour != .Folder {
		return ""
	}
	if note, ok := m.compare_note.?; ok {
		return tr(note)
	}
	prog, _ := ui.need(gtx, query.Progress{}, query.Progress_Result)
	if prog == nil || prog.state != .Done {
		return ""
	}
	h, _ := ui.need(gtx, query.History{generation = m.generation}, query.History_Result)
	if h == nil || h.generation != m.generation || !h.ready {
		return ""
	}
	if !h.kept {
		return tr(.Not_Kept)
	}
	if len(h.snapshots) == 0 {
		return tr(.Baseline_Saved)
	}
	if h.failed {
		return tr(.Earlier_Unreadable)
	}
	return tr(.Earlier_Saved)
}

// CHIP_PAD is the space either side of a chip's swatch and name, inside its pill.
CHIP_PAD :: f32(6)

/*
legend names the colours of colouring by type, a chip for each kind in turn,
wrapping onto more lines where the panel is narrow. A chip under the pointer lights
every entry of its kind; a click turns it on or off, and while any is on, only the
kinds that are keep their colour.
*/
@(private)
legend :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if ui.wrap(gtx, gap = LEGEND_GAP, line_gap = LEGEND_LINE_GAP, align = .Center) {
		for kind in Kind {
			if !legend_shown(kind) {
				continue
			}
			sc := ui.scope_open(gtx, kind)
			on := kind in m.kinds_on
			hovered, clicked := chip(gtx, kind, on, m.kinds_on != {})
			if hovered {
				m.kind_hover = kind
			}
			if clicked {
				m.kinds_on ~= {kind}
			}
			ui.scope_close(&sc)
		}

		// What is no kind of content is grey, and says so.
		ui.inset(gtx, {left = CHIP_PAD})
		if ui.row(gtx, gap = LEGEND_INSET, align = .Center) {
			swatch(gtx, kind_colour(.Other))
			primer.text(
				gtx,
				tr(.Kind_Folders_Other),
				.Small,
				color = primer.color(.Fg_Color_Muted),
			)
		}
	}
}

/*
chip is one kind's toggle: its swatch and name in a pill that tints under the
pointer and fills while it is on. While others are on and it is not, its swatch is
grey, as its entries are.
*/
@(private)
chip :: proc(
	gtx: ^ui.Ctx,
	kind: Kind,
	on, any_on: bool,
	loc := #caller_location,
) -> (
	hovered, clicked: bool,
) {
	st := primer.text_style(.Small)
	name := tr(KIND_NAMES[kind])
	para := design.layout_style(gtx, name, st, primer.font_for(gtx, st.weight))
	size := ops.Size{2 * CHIP_PAD + LEGEND_DOT + LEGEND_INSET + para.width, st.line_height}
	// The tooltip is drawn over the chip, not at the legend's start.
	tip_stack := ui.stack_open(gtx)
	defer ui.close(&tip_stack)

	p := ui.widget_open(gtx, loc = loc)
	box := ops.Rect{0, 0, size.x, size.y}
	c := design.control(gtx, p.id, box, .Live)
	pill := ops.Round_Rect{box, size.y / 2}
	switch {
	case on:
		ops.fill(gtx.scene, pill, primer.color(.Control_Bg_Color_Selected))
		ops.stroke(gtx.scene, pill, primer.color(.Border_Color_Default), {width = 1})
	case c.hovered:
		ops.fill(gtx.scene, pill, primer.color(.Control_Transparent_Bg_Color_Hover))
		ops.stroke(gtx.scene, pill, primer.color(.Border_Color_Default), {width = 1})
	case:
		// A pill at rest, so a chip reads as the filter it is.
		ops.stroke(gtx.scene, pill, primer.color(.Border_Color_Muted), {width = 1})
	}
	dot := kind_colour(.Other if any_on && !on else kind)
	ops.fill(gtx.scene, ui.circle({CHIP_PAD + LEGEND_DOT / 2, size.y / 2}, LEGEND_DOT / 2), dot)
	ink := primer.color(.Fg_Color_Default if on else .Fg_Color_Muted)
	design.draw_paragraph(
		gtx,
		para,
		{CHIP_PAD + LEGEND_DOT + LEGEND_INSET, (size.y - para.height) / 2},
		ink,
	)
	design.listen(gtx, c.st, p.id, box, design.CLICK_KINDS, .Pointer)
	ops.tag(gtx.scene, p.id, name)
	design.paint_focus_visible_ring(gtx, c, box, design.corners_all(size.y / 2), primer.focus_outline())
	ui.semantics(gtx, &p, {role = .Checkbox, label = name, states = {.Checked} if on else {}})
	ui.widget_close(gtx, &p, {size = size})
	primer.tooltip(gtx, trf(gtx, .Show_Only, name), ui.last_widget(gtx))
	return c.hovered, c.clicked
}

// swatch is a legend's dot of colour c.
@(private)
swatch :: proc(gtx: ^ui.Ctx, c: ops.Color, loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	ops.fill(gtx.scene, ui.circle({LEGEND_DOT / 2, LEGEND_DOT / 2}, LEGEND_DOT / 2), c)
	ui.widget_close(gtx, &p, {size = {LEGEND_DOT, LEGEND_DOT}})
}
