package leita_view

import "jm:ui"
import "jm:ui/primer"

// COMPACT_HEIGHT is the window height at or under which a dialog tightens its
// gaps and drops what only decorates, so that its body fits without scrolling
// in the smallest window, 480 by 360.
COMPACT_HEIGHT :: f32(400)

// compact is whether the window is short enough for compact dialogs.
@(private)
compact :: proc(gtx: ^ui.Ctx) -> bool {
	return gtx.viewport.y <= COMPACT_HEIGHT
}

// gap_in is a dialog column's gap, and the smaller of it and 8 when compact.
@(private)
gap_in :: proc(gtx: ^ui.Ctx, gap: f32) -> f32 {
	return min(gap, 8) if compact(gtx) else gap
}

// pinned_room is how tall a list may be under static content of static px (the
// content and the gap that parts it from the list): all of what the window
// leaves its dialog when the dialog covers it, and at most most when it floats.
// It is never under floor, so that a window too short for even that scrolls the
// body rather than draw a list nobody can read.
@(private)
pinned_room :: proc(gtx: ^ui.Ctx, static, most, floor: f32) -> f32 {
	if gtx.viewport.x < primer.NARROW_WIDTH {
		return max(gtx.viewport.y - RECORD_BODY - static, floor)
	}
	return max(min(gtx.viewport.y - RECORD_CHROME - static, most), floor)
}
