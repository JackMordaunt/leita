// The text a tester reads in place of the screen: the frame's semantic tree,
// compacted to windows, dialogs, headings, text and every control with its
// role, accessible name, state and value, in reading order.
package main

import "core:fmt"
import "core:math"
import "core:strings"
import "core:unicode/utf8"
import "jm:ui"
import "jm:ui/ops"

OUTLINE_LINES :: 150 // the most lines one look prints
ROWS_SHOWN :: 12 // the most rows of one list or table an outline spells out

Tree :: struct {
	f:        ^ui.Frame,
	parent:   []int,
	kids:     [][dynamic]int,
	roots:    [dynamic]int,
	focus:    ops.Area_Id,
	modal:    int, // the node of the topmost modal dialog, or -1
	overlay:  []bool, // drawn over its parent: a menu, a popover, a dialog
	window:   ops.Size,
}

// tree_build indexes the frame's semantic nodes. When a modal dialog is open
// its subtree is the only root: what is behind it cannot be reached.
tree_build :: proc(p: ^ui.Probe, temp := context.temp_allocator) -> Tree {
	t := Tree {
		f      = ui.probe_current(p),
		focus  = p.router.focus,
		modal  = -1,
		window = p.size,
	}
	n := len(t.f.nodes)
	index := make(map[ops.Area_Id]int, temp)
	for node, i in t.f.nodes {index[node.id] = i}
	t.parent = make([]int, n, temp)
	t.kids = make([][dynamic]int, n, temp)
	t.overlay = make([]bool, n, temp)
	t.roots = make([dynamic]int, temp)
	for node, i in t.f.nodes {
		at, ok := index[node.parent]
		t.parent[i] = at if ok && node.parent != 0 && at != i else -1
		t.kids[i] = make([dynamic]int, temp)
	}
	for i in 0 ..< n {
		p, layer := t.parent[i], t.f.nodes[i].layer
		t.overlay[i] = (p < 0 && layer > 0) || (p >= 0 && layer > t.f.nodes[p].layer)
		if t.parent[i] < 0 {
			append(&t.roots, i)
		} else {
			append(&t.kids[t.parent[i]], i)
		}
	}
	for node, i in t.f.nodes {
		if node.semantics.role == .Dialog && (.Modal in node.semantics.states || node.layer > 0) {
			t.modal = i
		}
	}
	if t.modal >= 0 {
		clear(&t.roots)
		append(&t.roots, t.modal)
	}
	return t
}

interactive :: proc(r: ops.Role) -> bool {
	#partial switch r {
	case .Button, .Checkbox, .Radio, .Switch, .Slider, .Text_Field, .Combo_Box, .Tab, .Link,
	     .Menu_Item, .Menu_Item_Checkbox, .Menu_Item_Radio, .Option, .List_Item, .Tree_Item,
	     .Password_Field:
		return true
	}
	return false
}

// skipped roles never name a control a tester could ask for.
nameable :: proc(r: ops.Role) -> bool {
	#partial switch r {
	case .Presentation, .Separator, .Tooltip, .Unknown:
		return false
	}
	return true
}

visible :: proc(t: ^Tree, i: int) -> bool {
	r := t.f.nodes[i].rect
	return r.w > 0 && r.h > 0 && r.x < t.window.x && r.y < t.window.y && r.x + r.w > 0 && r.y + r.h > 0
}

// candidates walks the reachable tree in reading order and calls visit for each
// node a name could mean.
candidates :: proc(t: ^Tree, out: ^[dynamic]int) {
	walk :: proc(t: ^Tree, i: int, out: ^[dynamic]int) {
		n := t.f.nodes[i]
		if nameable(n.semantics.role) && ui.semantic_label(t.f, n.semantics) != "" && visible(t, i) {
			append(out, i)
		}
		for k in t.kids[i] {walk(t, k, out)}
	}
	for r in t.roots {walk(t, r, out)}
}

label_of :: proc(t: ^Tree, i: int) -> string {
	return ui.semantic_label(t.f, t.f.nodes[i].semantics)
}

fold :: proc(s: string, temp := context.temp_allocator) -> string {
	return strings.to_lower(strings.trim_space(s), temp)
}

// matches lists the nodes a name means, best first: exact names before partial
// ones, controls before text, then reading order. Indexes (#2) count into it.
matches :: proc(t: ^Tree, name: string, temp := context.temp_allocator) -> [dynamic]int {
	all := make([dynamic]int, temp)
	candidates(t, &all)
	want := fold(name, temp = temp)
	out := make([dynamic]int, temp)
	for pass in 0 ..< 4 {
		for i in all {
			label := fold(label_of(t, i), temp = temp)
			ctl := interactive(t.f.nodes[i].semantics.role)
			ok := false
			switch pass {
			case 0: ok = ctl && label == want
			case 1: ok = !ctl && label == want
			case 2: ok = ctl && strings.contains(label, want)
			case 3: ok = !ctl && strings.contains(label, want)
			}
			if ok {append(&out, i)}
		}
		if len(out) > 0 {break}
	}
	return out
}

// nearest names the controls whose names are closest to name.
nearest :: proc(t: ^Tree, name: string, limit := 6, temp := context.temp_allocator) -> []string {
	all := make([dynamic]int, temp)
	candidates(t, &all)
	want := fold(name, temp = temp)
	Scored :: struct {
		label: string,
		score: int,
	}
	seen := make(map[string]bool, temp)
	scored := make([dynamic]Scored, temp)
	for i in all {
		if !interactive(t.f.nodes[i].semantics.role) {continue}
		label := label_of(t, i)
		if seen[label] {continue}
		seen[label] = true
		l := fold(label, temp = temp)
		score := distance(l, want, temp = temp)
		if strings.contains(l, want) || strings.contains(want, l) {score = min(score, 1)}
		append(&scored, Scored{label, score})
	}
	for a in 1 ..< len(scored) {
		for b := a; b > 0 && scored[b].score < scored[b - 1].score; b -= 1 {
			scored[b], scored[b - 1] = scored[b - 1], scored[b]
		}
	}
	out := make([dynamic]string, temp)
	for s in scored[:min(limit, len(scored))] {append(&out, s.label)}
	return out[:]
}

distance :: proc(a, b: string, temp := context.temp_allocator) -> int {
	ra := utf8.string_to_runes(a, temp)
	rb := utf8.string_to_runes(b, temp)
	prev := make([]int, len(rb) + 1, temp)
	cur := make([]int, len(rb) + 1, temp)
	for j in 0 ..= len(rb) {prev[j] = j}
	for i in 1 ..= len(ra) {
		cur[0] = i
		for j in 1 ..= len(rb) {
			cost := 0 if ra[i - 1] == rb[j - 1] else 1
			cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
		}
		prev, cur = cur, prev
	}
	return prev[len(rb)]
}

// Line is one outline line: its text, and the same without bounds, which is what
// a later look is compared against.
Line :: struct {
	text: string,
	core: string,
}

Outliner :: struct {
	t:      ^Tree,
	lines:  [dynamic]Line,
	counts: map[string][dynamic]int, // folded name -> its matches, for #k
	last:   string,
	below:  int, // controls and headings outside the window, not listed
}

// outline writes the lines of the frame, uncapped.
outline :: proc(t: ^Tree, temp := context.temp_allocator) -> []Line {
	o := Outliner {
		t      = t,
		lines  = make([dynamic]Line, temp),
		counts = make(map[string][dynamic]int, temp),
	}
	// What floats over the window is read first: it is where the person is.
	for i in 0 ..< len(t.f.nodes) {
		if t.overlay[i] && reaches(t, i) {
			push(&o, 0, "-- on top of the window --", "", temp = temp)
			emit(&o, i, 0, true, temp = temp)
		}
	}
	for r in t.roots {emit(&o, r, 0, temp = temp)}
	if o.below > 0 {
		push(&o, 0, fmt.aprintf("(%d more control(s) or heading(s) are out of view, above or below; scroll to reach them)", o.below, allocator = temp), "", temp = temp)
	}
	return o.lines[:]
}

short :: proc(s: string, n := 90, temp := context.temp_allocator) -> string {
	one, _ := strings.replace_all(strings.trim_space(s), "\n", " ", temp)
	if utf8.rune_count_in_string(one) <= n {return one}
	runes := utf8.string_to_runes(one, temp)
	return fmt.aprintf("%s…", utf8.runes_to_string(runes[:n], temp), allocator = temp)
}

round10 :: proc(v: f32) -> int {
	return int(math.round(v / 10)) * 10
}

bounds :: proc(r: ops.Rect, temp := context.temp_allocator) -> string {
	return fmt.aprintf("@%d,%d %dx%d", round10(r.x), round10(r.y), round10(r.w), round10(r.h), allocator = temp)
}

states_of :: proc(o: ^Outliner, i: int, temp := context.temp_allocator) -> string {
	n := o.t.f.nodes[i]
	b := strings.builder_make(temp)
	add :: proc(b: ^strings.Builder, w: string) {
		if strings.builder_len(b^) > 0 {strings.write_string(b, ", ")}
		strings.write_string(b, w)
	}
	s := n.semantics.states
	if .Checked in s {add(&b, "checked")}
	if .Mixed in s {add(&b, "mixed")}
	if .Selected in s {add(&b, "selected")}
	if .Expandable in s {add(&b, "expanded" if .Expanded in s else "collapsed")}
	if .Disabled in s {add(&b, "disabled")}
	if .Readonly in s {add(&b, "readonly")}
	if .Required in s {add(&b, "required")}
	if .Invalid in s {add(&b, "invalid")}
	if .Busy in s {add(&b, "busy")}
	if .Current in s || .Current_Page in s {add(&b, "current")}
	if o.t.focus != 0 && n.id == o.t.focus {add(&b, "focused")}
	return strings.to_string(b)
}

push :: proc(o: ^Outliner, depth: int, core, at: string, temp := context.temp_allocator) {
	indent := strings.repeat("  ", min(depth, 6), temp)
	text := fmt.aprintf("%s%s", indent, core, allocator = temp)
	if at != "" {text = fmt.aprintf("%s  %s", text, at, allocator = temp)}
	// Focus moves with every key press, so it is left out of what a later look
	// is compared with.
	stable, _ := strings.replace_all(core, ", focused", "", temp)
	stable, _ = strings.replace_all(stable, " [focused]", "", temp)
	append(&o.lines, Line{text, fmt.aprintf("%s%s", indent, stable, allocator = temp)})
}

// named is the quoted name, and "#k of n" when others share it.
named :: proc(o: ^Outliner, i: int, temp := context.temp_allocator) -> string {
	label := label_of(o.t, i)
	key := fold(label, temp = temp)
	list, have := o.counts[key]
	if !have {
		list = matches(o.t, label, temp = temp)
		o.counts[key] = list
	}
	q := fmt.aprintf("%q", short(label, temp = temp), allocator = temp)
	if len(list) > 1 {
		for m, k in list {
			if m == i {return fmt.aprintf("%s #%d/%d", q, k + 1, len(list), allocator = temp)}
		}
	}
	return q
}

section :: proc(r: ops.Role) -> bool {
	#partial switch r {
	case .Dialog, .Menu, .List, .Table, .Tree, .Grid, .List_Box, .Tab_List, .Toolbar, .Navigation,
	     .Region, .Tab_Panel, .Radio_Group, .Status, .Alert:
		return true
	}
	return false
}

row_like :: proc(r: ops.Role) -> bool {
	#partial switch r {
	case .Row, .List_Item, .Tree_Item, .Option, .Grid_Cell:
		return true
	}
	return false
}

cells :: proc(o: ^Outliner, i: int, out: ^[dynamic]string, temp := context.temp_allocator) {
	for k in o.t.kids[i] {
		n := o.t.f.nodes[k]
		#partial switch n.semantics.role {
		case .Cell, .Text, .Grid_Cell:
			if l := label_of(o.t, k); l != "" {append(out, short(l, 40, temp = temp))}
		case .Presentation, .Group:
			cells(o, k, out, temp = temp)
		}
	}
}

emit :: proc(o: ^Outliner, i: int, depth: int, top := false, temp := context.temp_allocator) {
	t := o.t
	if t.overlay[i] && !top {return}
	n := t.f.nodes[i]
	role := n.semantics.role
	label := label_of(t, i)
	at := bounds(n.rect, temp = temp)
	state := states_of(o, i, temp = temp)
	suffix := ""
	if state != "" {suffix = fmt.aprintf(" [%s]", state, allocator = temp)}
	value := ""
	if n.semantics.value != "" {value = fmt.aprintf(" value=%q", short(n.semantics.value, 60, temp = temp), allocator = temp)}
	if n.semantics.description != "" && interactive(role) {
		value = fmt.aprintf("%s hint=%q", value, short(n.semantics.description, 60, temp = temp), allocator = temp)
	}
	switch {
	case role == .Presentation || role == .Separator || role == .Unknown:
		for k in t.kids[i] {emit(o, k, depth, temp = temp)}
		return
	case role == .Tooltip:
		push(o, depth, fmt.aprintf("tooltip %q", short(label, temp = temp), allocator = temp), at, temp = temp)
		return
	case !visible(t, i) && role != .Dialog:
		if interactive(role) || role == .Heading {o.below += 1}
		for k in t.kids[i] {emit(o, k, depth, temp = temp)}
		return
	case role == .Heading:
		level := max(int(n.semantics.level), 1)
		push(o, depth, fmt.aprintf("heading L%d %q", level, short(label, temp = temp), allocator = temp), at, temp = temp)
		for k in t.kids[i] {
			if t.f.nodes[k].semantics.role != .Text {emit(o, k, depth, temp = temp)}
		}
		return
	case role == .Text:
		if label == "" || label == o.last {return}
		o.last = label
		push(o, depth, fmt.aprintf("text %q", short(label, temp = temp), allocator = temp), "", temp = temp)
		return
	case role == .Row:
		parts := make([dynamic]string, temp)
		cells(o, i, &parts, temp = temp)
		name := label if label != "" else (parts[0] if len(parts) > 0 else "")
		joined := strings.join(parts[:], " | ", temp)
		push(o, depth, fmt.aprintf("row %q: %s%s", short(name, 40, temp = temp), joined, suffix, allocator = temp), at, temp = temp)
		return
	case interactive(role):
		core := fmt.aprintf("%s %s%s%s", ui.role_name(role), named(o, i, temp = temp), value, suffix, allocator = temp)
		push(o, depth, core, at, temp = temp)
		for k in t.kids[i] {
			kr := t.f.nodes[k].semantics.role
			if kr == .Text && label_of(t, k) == label {continue}
			emit(o, k, depth + 1, temp = temp)
		}
		return
	case section(role):
		title := fmt.aprintf("%s %q%s", ui.role_name(role), short(label, temp = temp), suffix, allocator = temp) if label != "" else fmt.aprintf("%s%s", ui.role_name(role), suffix, allocator = temp)
		if role == .Dialog {title = fmt.aprintf("DIALOG %q%s", short(label, temp = temp), suffix, allocator = temp)}
		push(o, depth, title, at if role == .Dialog else "", temp = temp)
		o.last = ""
		rows := 0
		hidden := 0
		for k in t.kids[i] {
			if row_like(t.f.nodes[k].semantics.role) {
				rows += 1
				if rows > ROWS_SHOWN {
					hidden += 1
					continue
				}
			}
			emit(o, k, depth + 1, temp = temp)
		}
		if hidden > 0 {
			push(o, depth + 1, fmt.aprintf("… %d more rows not listed; scroll %q to see them", hidden, short(label if label != "" else ui.role_name(role), 40, temp = temp), allocator = temp), "", temp = temp)
		}
		return
	}
	// Anything else with a name is read as text; its children follow.
	if label != "" && label != o.last && role != .Group && role != .Cell {
		o.last = label
		push(o, depth, fmt.aprintf("%s %q%s%s", ui.role_name(role), short(label, temp = temp), value, suffix, allocator = temp), at, temp = temp)
	}
	for k in t.kids[i] {emit(o, k, depth, temp = temp)}
}

// dialogs names the dialogs and notices the frame shows, for the one-line summary.
summary :: proc(t: ^Tree, temp := context.temp_allocator) -> (dialogs, notices: []string) {
	d := make([dynamic]string, temp)
	nn := make([dynamic]string, temp)
	for node, i in t.f.nodes {
		l := ui.semantic_label(t.f, node.semantics)
		if l == "" {continue}
		#partial switch node.semantics.role {
		case .Dialog:
			append(&d, short(l, 60, temp = temp))
		case .Status, .Alert:
			if visible(t, i) {append(&nn, short(l, 100, temp = temp))}
		}
	}
	return d[:], nn[:]
}

// reaches is whether node i is below the roots a look starts from.
reaches :: proc(t: ^Tree, i: int) -> bool {
	for at := i; at >= 0; at = t.parent[at] {
		for r in t.roots {
			if r == at {return true}
		}
	}
	// An overlay whose parent chain misses the roots (a menu over a window
	// while a dialog is open) is still on top, unless a dialog hides it.
	return t.modal < 0 || i == t.modal
}

// ---- notices -------------------------------------------------------------

// Note is a notice or toast the session saw, and for how long. A toast lives
// 5 s but a command settles for longer, so the last frame alone would miss it.
Note :: struct {
	text:    string,
	actions: string, // "[Show] [Undo]", or ""
	first:   f64, // simulated seconds when first seen
	last:    f64, // and when last seen
	open:    bool, // seen at the latest sample
}

// note_sample records the notices the frame shows, and closes those it no
// longer does.
note_sample :: proc(s: ^Session, t: ^Tree, temp := context.temp_allocator) {
	now := now(s)
	for &n in s.notes {n.open = false}
	for node, i in t.f.nodes {
		l := ui.semantic_label(t.f, node.semantics)
		if l == "" {continue}
		#partial switch node.semantics.role {
		case .Status, .Alert:
			if !visible(t, i) {continue}
			acts := strings.builder_make(temp)
			collect_actions(t, i, &acts)
			text := short(l, 100, temp = temp)
			found := false
			for &n in s.notes {
				if n.text == text && !n.open && n.last >= now - 0.2 {
					n.open, n.last, found = true, now, true
					break
				}
			}
			if !found {
				append(&s.notes, Note{text = strings.clone(text), actions = strings.clone(strings.to_string(acts)), first = now, last = now, open = true})
			}
		}
	}
}

@(private = "file")
collect_actions :: proc(t: ^Tree, i: int, b: ^strings.Builder, temp := context.temp_allocator) {
	for k in t.kids[i] {
		n := t.f.nodes[k]
		if n.semantics.role == .Button {
			if l := ui.semantic_label(t.f, n.semantics); l != "" {
				if strings.builder_len(b^) > 0 {strings.write_byte(b, ' ')}
				fmt.sbprintf(b, "[%s]", short(l, 30, temp = temp))
			}
		}
		collect_actions(t, k, b, temp = temp)
	}
}

// note_lines says every notice seen since the current command began, still
// showing or already gone.
note_lines :: proc(s: ^Session, temp := context.temp_allocator) -> []string {
	out := make([dynamic]string, temp)
	for n in s.notes {
		if !n.open && n.last < s.since {continue}
		when_ := "showing" if n.open else fmt.aprintf("gone after %.0f s", max(n.last - n.first, 0.05) + 0.05, allocator = temp)
		acts := fmt.aprintf(" %s", n.actions, allocator = temp) if n.actions != "" else ""
		append(&out, fmt.aprintf("%q%s (%s)", n.text, acts, when_, allocator = temp))
	}
	return out[:]
}
