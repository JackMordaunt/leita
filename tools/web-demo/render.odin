package main

import "core:mem"
import "jm:ui"
import "jm:ui/ops"

foreign import browser_env "env"
foreign browser_env {
	@(link_name = "begin_frame") js_begin_frame :: proc "c" (w, h: f32) ---
	@(link_name = "end_frame") js_end_frame :: proc "c" () ---
	@(link_name = "save") js_save :: proc "c" () ---
	@(link_name = "restore") js_restore :: proc "c" () ---
	@(link_name = "transform") js_transform :: proc "c" (a, b, c, d, e, f: f64) ---
	@(link_name = "alpha") js_alpha :: proc "c" (value: f32) ---
	@(link_name = "path_begin") js_path_begin :: proc "c" () ---
	@(link_name = "path_move") js_path_move :: proc "c" (x, y: f32) ---
	@(link_name = "path_line") js_path_line :: proc "c" (x, y: f32) ---
	@(link_name = "path_cubic") js_path_cubic :: proc "c" (x1, y1, x2, y2, x3, y3: f32) ---
	@(link_name = "path_close") js_path_close :: proc "c" () ---
	@(link_name = "path_rect") js_path_rect :: proc "c" (x, y, w, h, radius: f32) ---
	@(link_name = "path_ellipse") js_path_ellipse :: proc "c" (x, y, w, h: f32) ---
	@(link_name = "path_clip") js_path_clip :: proc "c" (rule: i32) ---
	@(link_name = "path_paint") js_path_paint :: proc "c" (color: u32, width: f32, cap, join, rule: i32) ---
	@(link_name = "linear_gradient") js_linear_gradient :: proc "c" (x0, y0, x1, y1: f32) ---
	@(link_name = "radial_gradient") js_radial_gradient :: proc "c" (x, y, radius: f32) ---
	@(link_name = "gradient_stop") js_gradient_stop :: proc "c" (t: f32, color: u32) ---
	@(link_name = "path_gradient") js_path_gradient :: proc "c" (width: f32, cap, join, rule: i32) ---
	@(link_name = "shadow") js_shadow :: proc "c" (x, y, w, h, radius, blur: f32, color: u32) ---
	@(link_name = "glyph") js_glyph :: proc "c" (font: i32, size: f32, codepoint: u32, x, y: f32, color: u32) ---
	@(link_name = "measure_rune") js_measure_rune :: proc "c" (font: i32, size: f32, codepoint: u32) -> f32 ---
	@(link_name = "debug_tag") js_debug_tag :: proc "c" (ptr: rawptr, length: i32, x, y, w, h: f32) ---
	@(link_name = "cursor") js_cursor :: proc "c" (value: i32) ---
}

packed_color :: proc(c: ops.Color) -> u32 {
	return u32(c[0]) << 24 | u32(c[1]) << 16 | u32(c[2]) << 8 | u32(c[3])
}

browser_shaper :: proc() -> ui.Shaper {
	return {
		shape = proc(_: rawptr, font: ops.Font_Id, size: f32, text: string, allocator: mem.Allocator) -> ops.Glyph_Run {
			n := 0
			for _ in text { n += 1 }
			//review:ignore odin-allocator-parameter the browser shim runs one frame at a time on the temp allocator the overlay resets, as its host calls expect
			glyphs := make([]ops.Glyph, n, allocator)
			x: f32
			i := 0
			for r, at in text {
				glyphs[i] = {id = u32(r), cluster = u32(at), x = x, font = font}
				x += js_measure_rune(i32(font), size, u32(r))
				i += 1
			}
			return {font = font, size = size, glyphs = glyphs, advance = x}
		},
		metrics = proc(_: rawptr, _: ops.Font_Id, size: f32) -> ui.Font_Metrics {
			return {ascent = size * 0.8, descent = size * 0.2, line_gap = size * 0.15}
		},
	}
}

browser_transform :: proc(m: ops.Affine) {
	js_transform(m.a, m.b, m.c, m.d, m.e, m.f)
}

browser_path :: proc(scene: ^ops.Scene, shape: ops.Shape) -> i32 {
	js_path_begin()
	switch s in shape {
	case ops.Rect:
		js_path_rect(s.x, s.y, s.w, s.h, 0)
	case ops.Round_Rect:
		r := s.rect
		js_path_rect(r.x, r.y, r.w, r.h, s.radius)
	case ops.Ellipse:
		r := s.rect
		js_path_ellipse(r.x, r.y, r.w, r.h)
	case ops.Path_Ref:
		p := scene.paths[s.id]
		at := 0
		for verb in p.verbs {
			switch verb {
			case .Move:
				v := p.points[at]; at += 1
				js_path_move(v.x, v.y)
			case .Line:
				v := p.points[at]; at += 1
				js_path_line(v.x, v.y)
			case .Cubic:
				a, b, c := p.points[at], p.points[at + 1], p.points[at + 2]; at += 3
				js_path_cubic(a.x, a.y, b.x, b.y, c.x, c.y)
			case .Close:
				js_path_close()
			}
		}
		return i32(p.rule)
	}
	return 0
}

browser_paint :: proc(paint: ops.Paint, style: ops.Stroke_Style, rule: i32) {
	switch p in paint {
	case ops.Color:
		js_path_paint(packed_color(p), style.width, i32(style.cap), i32(style.join), rule)
	case ops.Linear_Gradient:
		js_linear_gradient(p.p0.x, p.p0.y, p.p1.x, p.p1.y)
		for stop in p.stops { js_gradient_stop(stop.t, packed_color(stop.color)) }
		js_path_gradient(style.width, i32(style.cap), i32(style.join), rule)
	case ops.Radial_Gradient:
		js_radial_gradient(p.center.x, p.center.y, p.radius)
		for stop in p.stops { js_gradient_stop(stop.t, packed_color(stop.color)) }
		js_path_gradient(style.width, i32(style.cap), i32(style.join), rule)
	case ops.Image_Paint:
		// The Leita scene uses vector icons. Image resources have no browser loader.
	}
}

paint :: proc(frame: ^ui.Frame, width, height: f32) {
	js_begin_frame(width, height)
	for draw in frame.draws {
		js_save()
		clip := draw.clip
		for clip != ui.NO_CLIP {
			c := frame.clips[clip]
			browser_transform(c.transform)
			rule := browser_path(frame.scene, c.shape)
			js_path_clip(rule)
			clip = c.parent
		}
		browser_transform(draw.transform)
		js_alpha(1 - draw.fade)
		switch cmd in draw.cmd {
		case ops.Fill:
			rule := browser_path(frame.scene, cmd.shape)
			browser_paint(cmd.paint, {}, rule)
		case ops.Stroke:
			rule := browser_path(frame.scene, cmd.shape)
			browser_paint(cmd.paint, cmd.style, rule)
		case ops.Glyphs:
			run := frame.scene.runs[cmd.run]
			for glyph in run.glyphs {
				js_glyph(i32(glyph.font), run.size, glyph.id, cmd.origin.x + glyph.x, cmd.origin.y + glyph.y, packed_color(cmd.color))
			}
		case ops.Shadow:
			r := cmd.rect
			js_shadow(r.x, r.y, r.w, r.h, cmd.radius, cmd.blur, packed_color(cmd.color))
		case ops.Image:
			// No image-backed widgets occur in this example disk.
		}
		js_restore()
	}
	for tag in frame.tags {
		r := tag.bounds
		if r == {} {
			for hit in frame.hits {
				if hit.area == tag.id {
					r = ops.transform_rect(hit.transform, ops.shape_bounds(frame.scene, hit.shape))
					break
				}
			}
		}
		js_debug_tag(raw_data(tag.name), i32(len(tag.name)), r.x, r.y, r.w, r.h)
	}
	js_end_frame()
}
