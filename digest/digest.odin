/*
Package leita_digest ranks directory growth between two measurements the caller
already has. It does not read a disk, a store, a setting, or the network,
and it does not send anything.

A path missing from a caller-supplied snapshot is not treated as zero or as
new. kept_min is the cutoff the caller recorded: it is stored on the report
and is not used to invent entries. A ranked row exists only when both
measurements state the same path as a directory and both measurements are
complete. Every other supplied path is
returned aside, with why it was not ranked.

A directory's bytes already include its children. Rows are never added
together. The bytes of a change are an unsigned magnitude and a direction, so
a swing across the whole u64 range does not wrap. Path bytes are kept as
given, including bytes that are not text.

The period of a report is the two measurements' own timestamps. It is set only
when both are known, in order, and inside the caller's window. A partial,
failed, or unknown measurement is never a complete report.
*/
package leita_digest

import "core:mem"
import "core:slice"
import "core:strings"

// Kind_Fact is what the caller actually knows about a path. Unstated is the
// zero value: a snapshot that did not record a kind must stay Unstated, and
// is not treated as a directory.
Kind_Fact :: enum u8 {
	Unstated,
	Directory,
	Not_Directory,
}

// Coverage is how complete a measurement is. Unknown is the zero value, so a
// caller that does not say gets no ranked growth.
Coverage :: enum u8 {
	Unknown,
	Complete,
	Partial,
	Failed,
}

// Reading is one path in one measurement. bytes is what that measurement says
// it held. kind and coverage are facts about this reading; they are not
// inferred from the path or from the other measurement.
Reading :: struct {
	path:     string,
	bytes:    u64,
	kind:     Kind_Fact,
	coverage: Coverage,
}

// Sample is one scan of a place, as far as the caller knows it. present is
// false when no snapshot falls in the window (never taken, or pruned). taken
// is meaningful only when taken_known is set: a zero timestamp is a real
// instant, and an unknown one is not stored as zero.
Sample :: struct {
	present:     bool,
	taken_known: bool,
	taken:       i64, // Unix seconds
	coverage:    Coverage,
	entries:     []Reading,
}

// Window is the inclusive range of Unix seconds the caller asked to cover.
Window :: struct {
	earliest: i64,
	latest:   i64,
}

// Status is what a caller may treat the report as. Complete is the only
// status of a digest that may be shown as finished. Unusable is the zero
// value.
Status :: enum u8 {
	Unusable,
	Complete,
	Partial,
	Failed,
	Baseline_Unknown,
}

// Direction is which way a known pair moved. The magnitude is never a signed
// quantity, so a change of max(u64) stays that large.
Direction :: enum u8 {
	Unchanged,
	Grew,
	Shrank,
}

// Unknown_Reason is why a supplied path is not a ranked directory row. A
// missing side is New_Or_Under_Cutoff or Gone_Or_Under_Cutoff: the entry may
// be new, deleted, or simply under the snapshot cutoff. It is not a measured
// zero.
Unknown_Reason :: enum u8 {
	Kind_Unstated,
	No_Baseline,
	New_Or_Under_Cutoff,
	Gone_Or_Under_Cutoff,
	Not_Directory,
	Kind_Conflict,
	Measurement_Partial,
	Measurement_Unknown,
}

// Period is the span a report is willing to name. earliest and latest are the
// caller's window. from and to are the two samples' timestamps, and exact is
// set only when those two are known, ordered, and inside the window. exact
// does not mean the digest succeeded.
Period :: struct {
	earliest: i64,
	latest:   i64,
	from:     i64,
	to:       i64,
	exact:    bool,
}

// Row is one directory whose bytes are known on both sides. path is owned by
// the report. magnitude is after-before when it grew, before-after when it
// shrank, and zero when it did not change.
Row :: struct {
	path:      string,
	before:    u64,
	after:     u64,
	direction: Direction,
	magnitude: u64,
}

// Unknown is a path that was supplied and not ranked. A byte count is set
// only where the matching *_known flag is set; a zero count with the flag
// clear is not a measurement of zero.
Unknown :: struct {
	path:           string,
	reason:         Unknown_Reason,
	baseline_known: bool,
	baseline_bytes: u64,
	current_known:  bool,
	current_bytes:  u64,
}

// Report is one comparison. complete is true only when status is Complete.
// rows are the known directory changes, largest growth first, then ties by
// path bytes, at most the caller's limit. omitted is how many known rows
// that limit left out. unknown is every other supplied path. kept_min is the
// cutoff the caller said the snapshots use; this package does not apply it
// by inventing entries.
Report :: struct {
	status:               Status,
	complete:             bool,
	period:               Period,
	kept_min:             u64,
	baseline_present:     bool,
	current_present:      bool,
	baseline_coverage:    Coverage,
	current_coverage:     Coverage,
	baseline_taken_known: bool,
	baseline_taken:       i64,
	current_taken_known:  bool,
	current_taken:        i64,
	rows:                 []Row,
	omitted:              int,
	unknown:              []Unknown,
}

// compare ranks directory growth from baseline to current inside window.
// top_limit is how many known rows to keep; the rest are counted in omitted.
// kept_min is recorded on the report and is not used to fill missing paths.
// Paths are copied into allocator. A negative limit, a window whose latest
// instant precedes its earliest, a timestamp outside the window, or two
// readings of one path in one sample is Unusable and carries no rows.
compare :: proc(
	baseline, current: Sample,
	window: Window,
	top_limit: int,
	kept_min: u64,
	allocator := context.allocator,
) -> (
	out: Report,
) {
	stamp(&out, baseline, current, window, kept_min)
	if top_limit < 0 || window.earliest > window.latest || !time_in(current, window) {
		return finish(&out)
	}
	if current.coverage == .Unknown {
		return finish(&out)
	}
	if baseline.present &&
	   (!time_in(baseline, window) ||
			   baseline.taken > current.taken ||
			   baseline.coverage == .Unknown) {
		return finish(&out)
	}
	if current.coverage == .Failed ||
	   baseline.present && baseline.coverage == .Failed ||
	   entries_are(current, .Failed) ||
	   baseline.present && entries_are(baseline, .Failed) {
		out.status = .Failed
		note_period(&out)
		return finish(&out)
	}
	if duplicate_paths(current.entries, allocator) ||
	   baseline.present && duplicate_paths(baseline.entries, allocator) {
		return finish(&out)
	}

	partial :=
		current.coverage == .Partial ||
		entries_are(current, .Partial) ||
		baseline.present && (baseline.coverage == .Partial || entries_are(baseline, .Partial))
	if !baseline.present {
		out.status = .Partial if partial else .Baseline_Unknown
		if !list_without_baseline(&out, current.entries, allocator) {
			abandon(&out, allocator)
		}
		return finish(&out)
	}

	out.status = .Partial if partial else .Complete
	note_period(&out)
	if !pair(&out, baseline.entries, current.entries, top_limit, allocator) {
		abandon(&out, allocator)
	}
	return finish(&out)
}

// destroy frees the paths and lists compare allocated. It leaves the counts
// and timestamps. allocator is the one passed to compare.
destroy :: proc(report: ^Report, allocator := context.allocator) {
	if report == nil {
		return
	}
	for row in report.rows {
		delete(row.path, allocator)
	}
	delete(report.rows, allocator)
	for item in report.unknown {
		delete(item.path, allocator)
	}
	delete(report.unknown, allocator)
	report.rows = nil
	report.unknown = nil
	report.omitted = 0
}

@(private)
stamp :: proc(out: ^Report, baseline, current: Sample, window: Window, kept_min: u64) {
	out.kept_min = kept_min
	out.period.earliest = window.earliest
	out.period.latest = window.latest
	out.baseline_present = baseline.present
	out.current_present = current.present
	if baseline.present {
		out.baseline_coverage = baseline.coverage
		out.baseline_taken_known = baseline.taken_known
		if baseline.taken_known {
			out.baseline_taken = baseline.taken
		}
	}
	if current.present {
		out.current_coverage = current.coverage
		out.current_taken_known = current.taken_known
		if current.taken_known {
			out.current_taken = current.taken
		}
	}
}

@(private)
finish :: proc(out: ^Report) -> Report {
	out.complete = out.status == .Complete
	return out^
}

@(private)
note_period :: proc(out: ^Report) {
	if out.baseline_present &&
	   out.current_present &&
	   out.baseline_taken_known &&
	   out.current_taken_known &&
	   out.baseline_taken <= out.current_taken &&
	   out.baseline_taken >= out.period.earliest &&
	   out.current_taken <= out.period.latest {
		out.period.from = out.baseline_taken
		out.period.to = out.current_taken
		out.period.exact = true
	}
}

@(private)
time_in :: proc(sample: Sample, window: Window) -> bool {
	return(
		sample.present &&
		sample.taken_known &&
		sample.taken >= window.earliest &&
		sample.taken <= window.latest \
	)
}

@(private)
entries_are :: proc(sample: Sample, coverage: Coverage) -> bool {
	for entry in sample.entries {
		if entry.coverage == coverage {
			return true
		}
	}
	return false
}

@(private)
duplicate_paths :: proc(entries: []Reading, allocator := context.allocator) -> bool {
	seen := make(map[string]bool, allocator)
	defer delete(seen)

	for entry in entries {
		if entry.path in seen {
			return true
		}
		seen[entry.path] = true
	}
	return false
}

@(private)
own :: proc(path: string, allocator: mem.Allocator) -> (string, bool) {
	cloned, err := strings.clone(path, allocator)
	if err != nil {
		return "", false
	}
	return cloned, true
}

@(private)
abandon :: proc(out: ^Report, allocator: mem.Allocator) {
	destroy(out, allocator)
	out.status = .Unusable
	out.period.exact = false
	out.period.from = 0
	out.period.to = 0
}

@(private)
list_without_baseline :: proc(
	out: ^Report,
	entries: []Reading,
	allocator := context.allocator,
) -> bool {
	found := make([dynamic]Unknown, allocator)
	for entry in entries {
		item, ok := unknown_of(entry, reason_without_baseline(entry), allocator)
		if !ok {
			free_unknown(&found, allocator)
			return false
		}
		item.current_known = entry.coverage == .Complete
		if item.current_known {
			item.current_bytes = entry.bytes
		}
		append(&found, item)
	}
	return keep_unknown(out, &found)
}

@(private)
reason_without_baseline :: proc(entry: Reading) -> Unknown_Reason {
	#partial switch entry.coverage {
	case .Partial:
		return .Measurement_Partial
	case .Unknown:
		return .Measurement_Unknown
	}
	switch entry.kind {
	case .Directory:
		return .No_Baseline
	case .Unstated:
		return .Kind_Unstated
	case .Not_Directory:
		return .Not_Directory
	}
	return .Kind_Unstated
}

@(private)
pair :: proc(
	out: ^Report,
	baseline, current: []Reading,
	top_limit: int,
	allocator := context.allocator,
) -> bool {
	index := make(map[string]int, allocator)
	defer delete(index)

	for entry, i in baseline {
		index[entry.path] = i
	}

	used := make([]bool, len(baseline), allocator)
	defer delete(used, allocator)

	known := make([dynamic]Row, allocator)
	found := make([dynamic]Unknown, allocator)
	ok := true
	for entry in current {
		at, found_at := index[entry.path]
		if !found_at {
			ok = append_unpaired(&found, entry, true, allocator)
		} else {
			used[at] = true
			ok = append_paired(&known, &found, baseline[at], entry, allocator)
		}
		if !ok {
			break
		}
	}
	if ok {
		for entry, i in baseline {
			if !used[i] {
				if !append_unpaired(&found, entry, false, allocator) {
					ok = false
					break
				}
			}
		}
	}
	if !ok {
		free_rows(&known, allocator)
		free_unknown(&found, allocator)
		return false
	}
	if !keep_rows(out, &known, top_limit, allocator) {
		free_unknown(&found, allocator)
		return false
	}
	return keep_unknown(out, &found)
}

@(private)
append_paired :: proc(
	known: ^[dynamic]Row,
	found: ^[dynamic]Unknown,
	before, after: Reading,
	allocator: mem.Allocator,
) -> bool {
	reason, ranked := pair_fate(before, after)
	if ranked {
		path, ok := own(after.path, allocator)
		if !ok {
			return false
		}
		direction, magnitude := delta(before.bytes, after.bytes)
		append(known, Row{path, before.bytes, after.bytes, direction, magnitude})
		return true
	}
	path, ok := own(after.path, allocator)
	if !ok {
		return false
	}
	append(
		found,
		Unknown {
			path = path,
			reason = reason,
			baseline_known = before.coverage == .Complete,
			baseline_bytes = before.bytes if before.coverage == .Complete else 0,
			current_known = after.coverage == .Complete,
			current_bytes = after.bytes if after.coverage == .Complete else 0,
		},
	)
	return true
}

@(private)
pair_fate :: proc(before, after: Reading) -> (reason: Unknown_Reason, ranked: bool) {
	if before.coverage == .Partial || after.coverage == .Partial {
		return .Measurement_Partial, false
	}
	if before.coverage == .Unknown || after.coverage == .Unknown {
		return .Measurement_Unknown, false
	}
	if before.kind == .Directory && after.kind == .Directory {
		return {}, true
	}
	if before.kind == .Unstated || after.kind == .Unstated {
		return .Kind_Unstated, false
	}
	if before.kind == .Directory || after.kind == .Directory {
		return .Kind_Conflict, false
	}
	return .Not_Directory, false
}

@(private)
append_unpaired :: proc(
	found: ^[dynamic]Unknown,
	entry: Reading,
	in_current: bool,
	allocator: mem.Allocator,
) -> bool {
	item, ok := unknown_of(entry, reason_unpaired(entry, in_current), allocator)
	if !ok {
		return false
	}
	if entry.coverage == .Complete {
		if in_current {
			item.current_known = true
			item.current_bytes = entry.bytes
		} else {
			item.baseline_known = true
			item.baseline_bytes = entry.bytes
		}
	}
	append(found, item)
	return true
}

@(private)
reason_unpaired :: proc(entry: Reading, in_current: bool) -> Unknown_Reason {
	#partial switch entry.coverage {
	case .Partial:
		return .Measurement_Partial
	case .Unknown:
		return .Measurement_Unknown
	}
	switch entry.kind {
	case .Directory:
		return .New_Or_Under_Cutoff if in_current else .Gone_Or_Under_Cutoff
	case .Unstated:
		return .Kind_Unstated
	case .Not_Directory:
		return .Not_Directory
	}
	return .Kind_Unstated
}

@(private)
unknown_of :: proc(
	entry: Reading,
	reason: Unknown_Reason,
	allocator: mem.Allocator,
) -> (
	item: Unknown,
	ok: bool,
) {
	item.path, ok = own(entry.path, allocator)
	item.reason = reason
	return
}

// delta is the change from before to after. The magnitude is the difference
// of the two u64 values once the larger is known, so it does not wrap.
@(private)
delta :: proc(before, after: u64) -> (direction: Direction, magnitude: u64) {
	if after > before {
		return .Grew, after - before
	}
	if after < before {
		return .Shrank, before - after
	}
	return .Unchanged, 0
}

@(private)
keep_rows :: proc(
	out: ^Report,
	known: ^[dynamic]Row,
	top_limit: int,
	allocator: mem.Allocator,
) -> bool {
	slice.stable_sort_by(known[:], row_before)
	kept := 0
	if top_limit > 0 {
		kept = min(top_limit, len(known))
	}
	for i in kept ..< len(known) {
		delete(known[i].path, allocator)
	}
	out.omitted = len(known) - kept
	if kept == 0 {
		delete(known^)
		out.rows = nil
		return true
	}
	out.rows = known[:kept]
	return true
}

@(private)
row_before :: proc(a, b: Row) -> bool {
	if a.direction != b.direction {
		return direction_rank(a.direction) > direction_rank(b.direction)
	}
	if a.magnitude != b.magnitude {
		if a.direction == .Shrank {
			return a.magnitude < b.magnitude
		}
		return a.magnitude > b.magnitude
	}
	return strings.compare(a.path, b.path) < 0
}

@(private)
direction_rank :: proc(direction: Direction) -> int {
	rank := 0
	switch direction {
	case .Grew:
		rank = 2
	case .Unchanged:
		rank = 1
	case .Shrank:
		rank = 0
	}
	return rank
}

@(private)
keep_unknown :: proc(out: ^Report, found: ^[dynamic]Unknown) -> bool {
	slice.stable_sort_by(found[:], unknown_before)
	if len(found) == 0 {
		delete(found^)
		out.unknown = nil
		return true
	}
	out.unknown = found[:]
	return true
}

@(private)
unknown_before :: proc(a, b: Unknown) -> bool {
	if a.reason != b.reason {
		return int(a.reason) < int(b.reason)
	}
	return strings.compare(a.path, b.path) < 0
}

@(private)
free_rows :: proc(known: ^[dynamic]Row, allocator: mem.Allocator) {
	for row in known {
		delete(row.path, allocator)
	}
	delete(known^)
}

@(private)
free_unknown :: proc(found: ^[dynamic]Unknown, allocator: mem.Allocator) {
	for item in found {
		delete(item.path, allocator)
	}
	delete(found^)
}
