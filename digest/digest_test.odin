package leita_digest

import "core:mem"
import "core:testing"

@(private)
KEPT_MIN :: u64(1 << 20)

@(private)
WEEK :: Window {
	earliest = 1_700_000_000,
	latest   = 1_700_000_000 + 7 * 24 * 60 * 60,
}

@(private)
dir :: proc(path: string, bytes: u64) -> Reading {
	return {path = path, bytes = bytes, kind = .Directory, coverage = .Complete}
}

@(private)
sample :: proc(taken: i64, entries: []Reading) -> Sample {
	return {
		present = true,
		taken_known = true,
		taken = taken,
		coverage = .Complete,
		entries = entries,
	}
}

@(private)
ranked :: proc(report: Report, path: string) -> (found: Row, ok: bool) {
	for row in report.rows {
		if row.path == path {
			return row, true
		}
	}
	return {}, false
}

@(private)
aside :: proc(report: Report, path: string) -> (found: Unknown, ok: bool) {
	for item in report.unknown {
		if item.path == path {
			return item, true
		}
	}
	return {}, false
}

@(test)
period_is_the_sample_timestamps_inside_the_window :: proc(t: ^testing.T) {
	baseline := sample(WEEK.earliest, []Reading{dir("a", 10)})
	current := sample(WEEK.latest, []Reading{dir("a", 12)})
	report := compare(baseline, current, WEEK, 10, KEPT_MIN)
	defer destroy(&report)

	testing.expect_value(t, report.status, Status.Complete)
	testing.expect(t, report.complete)
	testing.expect(t, report.period.exact)
	testing.expect_value(t, report.period.from, WEEK.earliest)
	testing.expect_value(t, report.period.to, WEEK.latest)
	testing.expect_value(t, report.period.earliest, WEEK.earliest)
	testing.expect_value(t, report.period.latest, WEEK.latest)
	testing.expect_value(t, report.kept_min, KEPT_MIN)

	same := sample(WEEK.earliest + 10, []Reading{dir("a", 10)})
	flat := compare(same, same, WEEK, 10, KEPT_MIN)
	defer destroy(&flat)

	testing.expect(t, flat.period.exact)
	testing.expect_value(t, flat.period.from, flat.period.to)

	early := sample(WEEK.earliest - 1, []Reading{dir("a", 10)})
	outside := compare(early, current, WEEK, 10, KEPT_MIN)
	defer destroy(&outside)

	testing.expect_value(t, outside.status, Status.Unusable)
	testing.expect(t, !outside.complete)
	testing.expect(t, !outside.period.exact)
	testing.expect_value(t, len(outside.rows), 0)
	testing.expect(t, outside.baseline_taken_known)
	testing.expect_value(t, outside.baseline_taken, WEEK.earliest - 1)

	late := current
	late.taken = WEEK.latest + 1
	after := compare(baseline, late, WEEK, 10, KEPT_MIN)
	defer destroy(&after)

	testing.expect_value(t, after.status, Status.Unusable)
	testing.expect(t, !after.period.exact)
	testing.expect_value(t, len(after.rows), 0)

	reversed := compare(current, baseline, WEEK, 10, KEPT_MIN)
	defer destroy(&reversed)

	testing.expect_value(t, reversed.status, Status.Unusable)
	testing.expect(t, !reversed.complete)
	testing.expect_value(t, len(reversed.rows), 0)

	unstamped := current
	unstamped.taken_known = false
	unstamped.taken = 42
	missing_time := compare(baseline, unstamped, WEEK, 10, KEPT_MIN)
	defer destroy(&missing_time)

	testing.expect_value(t, missing_time.status, Status.Unusable)
	testing.expect(t, !missing_time.current_taken_known)
	testing.expect_value(t, missing_time.current_taken, i64(0))

	backwards := WEEK
	backwards.earliest = WEEK.latest
	backwards.latest = WEEK.earliest
	swapped := compare(baseline, current, backwards, 10, KEPT_MIN)
	defer destroy(&swapped)

	testing.expect_value(t, swapped.status, Status.Unusable)
	testing.expect_value(t, len(swapped.rows), 0)
}

@(test)
known_growth_and_shrinkage_are_ranked_apart_from_each_other :: proc(t: ^testing.T) {
	baseline := sample(
		WEEK.earliest,
		[]Reading{dir("grow", 100), dir("shrink", 500), dir("same", 7)},
	)
	current := sample(WEEK.latest, []Reading{dir("grow", 140), dir("shrink", 450), dir("same", 7)})
	report := compare(baseline, current, WEEK, 10, KEPT_MIN)
	defer destroy(&report)

	testing.expect_value(t, report.status, Status.Complete)
	testing.expect_value(t, len(report.rows), 3)
	testing.expect_value(t, len(report.unknown), 0)
	testing.expect_value(t, report.omitted, 0)

	grew, grew_ok := ranked(report, "grow")
	testing.expect(t, grew_ok)
	testing.expect_value(t, grew.direction, Direction.Grew)
	testing.expect_value(t, grew.magnitude, u64(40))
	testing.expect_value(t, grew.before, u64(100))
	testing.expect_value(t, grew.after, u64(140))

	shrank, shrank_ok := ranked(report, "shrink")
	testing.expect(t, shrank_ok)
	testing.expect_value(t, shrank.direction, Direction.Shrank)
	testing.expect_value(t, shrank.magnitude, u64(50))
	testing.expect_value(t, shrank.before, u64(500))
	testing.expect_value(t, shrank.after, u64(450))

	held, held_ok := ranked(report, "same")
	testing.expect(t, held_ok)
	testing.expect_value(t, held.direction, Direction.Unchanged)
	testing.expect_value(t, held.magnitude, u64(0))
	testing.expect_value(t, report.rows[0].path, "grow")
	testing.expect_value(t, report.rows[1].path, "same")
	testing.expect_value(t, report.rows[2].path, "shrink")
}

@(test)
a_missing_baseline_is_unknown_and_not_zero :: proc(t: ^testing.T) {
	baseline := sample(WEEK.earliest, []Reading{dir("old", 8 << 20), dir("went", 6 << 20)})
	current := sample(WEEK.latest, []Reading{dir("old", (8 << 20) + 50), dir("fresh", 5 << 20)})
	report := compare(baseline, current, WEEK, 10, KEPT_MIN)
	defer destroy(&report)

	testing.expect_value(t, report.status, Status.Complete)
	testing.expect(t, report.complete)
	_, fresh_ranked := ranked(report, "fresh")
	testing.expect(t, !fresh_ranked)
	_, went_ranked := ranked(report, "went")
	testing.expect(t, !went_ranked)
	fresh, fresh_ok := aside(report, "fresh")
	testing.expect(t, fresh_ok)
	testing.expect_value(t, fresh.reason, Unknown_Reason.New_Or_Under_Cutoff)
	testing.expect(t, fresh.current_known)
	testing.expect_value(t, fresh.current_bytes, u64(5 << 20))
	testing.expect(t, !fresh.baseline_known)
	went, went_ok := aside(report, "went")
	testing.expect(t, went_ok)
	testing.expect_value(t, went.reason, Unknown_Reason.Gone_Or_Under_Cutoff)
	testing.expect(t, went.baseline_known)
	testing.expect_value(t, went.baseline_bytes, u64(6 << 20))
	testing.expect(t, !went.current_known)
	old, old_ok := ranked(report, "old")
	testing.expect(t, old_ok)
	testing.expect_value(t, old.direction, Direction.Grew)
	testing.expect_value(t, old.magnitude, u64(50))

	unstated := Reading {
		path     = "mystery",
		bytes    = 9 << 20,
		kind     = .Unstated,
		coverage = .Complete,
	}
	kindless := compare(
		sample(WEEK.earliest, []Reading{unstated}),
		sample(
			WEEK.latest,
			[]Reading{Reading{unstated.path, (9 << 20) + 10, .Unstated, .Complete}},
		),
		WEEK,
		10,
		KEPT_MIN,
	)
	defer destroy(&kindless)

	testing.expect_value(t, len(kindless.rows), 0)
	mystery, mystery_ok := aside(kindless, "mystery")
	testing.expect(t, mystery_ok)
	testing.expect_value(t, mystery.reason, Unknown_Reason.Kind_Unstated)

	gone := Sample {
		coverage = .Complete,
		entries  = []Reading{dir("only", 9 << 20)},
	}
	no_baseline := compare(
		gone,
		sample(WEEK.latest, []Reading{dir("only", 9 << 20)}),
		WEEK,
		10,
		KEPT_MIN,
	)
	defer destroy(&no_baseline)

	testing.expect_value(t, no_baseline.status, Status.Baseline_Unknown)
	testing.expect(t, !no_baseline.complete)
	testing.expect(t, !no_baseline.period.exact)
	testing.expect_value(t, len(no_baseline.rows), 0)
	testing.expect_value(t, no_baseline.omitted, 0)
	only, only_ok := aside(no_baseline, "only")
	testing.expect(t, only_ok)
	testing.expect_value(t, only.reason, Unknown_Reason.No_Baseline)
	testing.expect(t, only.current_known)
	testing.expect(t, !only.baseline_known)
	_, only_ranked := ranked(no_baseline, "only")
	testing.expect(t, !only_ranked)
}

@(test)
partial_failed_and_unknown_coverage_are_not_a_complete_report :: proc(t: ^testing.T) {
	baseline := sample(WEEK.earliest, []Reading{dir("a", 10), dir("b", 10)})
	partial_current := sample(WEEK.latest, []Reading{dir("a", 25), dir("b", 10)})
	partial_current.coverage = .Partial
	partial := compare(baseline, partial_current, WEEK, 10, KEPT_MIN)
	defer destroy(&partial)

	testing.expect_value(t, partial.status, Status.Partial)
	testing.expect(t, !partial.complete)
	testing.expect(t, partial.period.exact)
	testing.expect_value(t, partial.period.from, WEEK.earliest)
	testing.expect_value(t, partial.period.to, WEEK.latest)
	grew, grew_ok := ranked(partial, "a")
	testing.expect(t, grew_ok)
	testing.expect_value(t, grew.magnitude, u64(15))

	one_partial := sample(
		WEEK.latest,
		[]Reading{dir("a", 25), {path = "b", bytes = 40, kind = .Directory, coverage = .Partial}},
	)
	mixed := compare(baseline, one_partial, WEEK, 10, KEPT_MIN)
	defer destroy(&mixed)

	testing.expect_value(t, mixed.status, Status.Partial)
	testing.expect(t, !mixed.complete)
	_, a_ok := ranked(mixed, "a")
	testing.expect(t, a_ok)
	_, b_ranked := ranked(mixed, "b")
	testing.expect(t, !b_ranked)
	b, b_ok := aside(mixed, "b")
	testing.expect(t, b_ok)
	testing.expect_value(t, b.reason, Unknown_Reason.Measurement_Partial)

	failed_current := sample(WEEK.latest, []Reading{dir("a", 25)})
	failed_current.coverage = .Failed
	failed := compare(baseline, failed_current, WEEK, 10, KEPT_MIN)
	defer destroy(&failed)

	testing.expect_value(t, failed.status, Status.Failed)
	testing.expect(t, !failed.complete)
	testing.expect(t, failed.period.exact)
	testing.expect_value(t, len(failed.rows), 0)
	testing.expect_value(t, len(failed.unknown), 0)
	testing.expect_value(t, failed.omitted, 0)

	unknown_current := sample(WEEK.latest, []Reading{dir("a", 25)})
	unknown_current.coverage = .Unknown
	unknown := compare(baseline, unknown_current, WEEK, 10, KEPT_MIN)
	defer destroy(&unknown)

	testing.expect_value(t, unknown.status, Status.Unusable)
	testing.expect(t, !unknown.complete)
	testing.expect(t, !unknown.period.exact)
	testing.expect_value(t, len(unknown.rows), 0)
	testing.expect_value(t, len(unknown.unknown), 0)
}

@(test)
tied_growth_sorts_by_path_bytes_and_the_limit_counts_the_rest :: proc(t: ^testing.T) {
	baseline := sample(
		WEEK.earliest,
		[]Reading {
			dir("d", 1),
			dir("b", 1),
			dir("a", 1),
			dir("c", 1),
			dir("e", 100),
			dir("\x80", 5),
			dir("\x7f", 5),
		},
	)
	current := sample(
		WEEK.latest,
		[]Reading {
			dir("d", 12),
			dir("b", 10),
			dir("a", 10),
			dir("c", 10),
			dir("e", 97),
			dir("\x80", 15),
			dir("\x7f", 15),
		},
	)
	report := compare(baseline, current, WEEK, 3, KEPT_MIN)
	defer destroy(&report)

	testing.expect_value(t, report.status, Status.Complete)
	testing.expect_value(t, len(report.rows), 3)
	testing.expect_value(t, report.omitted, 4)
	testing.expect_value(t, report.rows[0].path, "d")
	testing.expect_value(t, report.rows[0].magnitude, u64(11))
	testing.expect_value(t, report.rows[1].path, "\x7f")
	testing.expect_value(t, report.rows[2].path, "\x80")
	_, e_ranked := ranked(report, "e")
	testing.expect(t, !e_ranked)

	none := compare(baseline, current, WEEK, 0, KEPT_MIN)
	defer destroy(&none)

	testing.expect_value(t, none.status, Status.Complete)
	testing.expect(t, none.complete)
	testing.expect_value(t, len(none.rows), 0)
	testing.expect_value(t, none.omitted, 7)
}

@(test)
a_parent_and_its_child_are_not_added :: proc(t: ^testing.T) {
	baseline := sample(
		WEEK.earliest,
		[]Reading {
			dir("team", 1000),
			dir("team/app", 100),
			dir("team/app/leaf", 40),
			dir("team/.hidden", 5),
		},
	)
	current := sample(
		WEEK.latest,
		[]Reading {
			dir("team", 1300),
			dir("team/app", 250),
			dir("team/app/leaf", 80),
			dir("team/.hidden", 9),
		},
	)
	report := compare(baseline, current, WEEK, 10, KEPT_MIN)
	defer destroy(&report)

	testing.expect_value(t, len(report.rows), 4)
	testing.expect_value(t, report.omitted, 0)
	parent, parent_ok := ranked(report, "team")
	testing.expect(t, parent_ok)
	child, child_ok := ranked(report, "team/app")
	testing.expect(t, child_ok)
	leaf, leaf_ok := ranked(report, "team/app/leaf")
	testing.expect(t, leaf_ok)
	hidden, hidden_ok := ranked(report, "team/.hidden")
	testing.expect(t, hidden_ok)
	testing.expect_value(t, parent.magnitude, u64(300))
	testing.expect_value(t, child.magnitude, u64(150))
	testing.expect_value(t, leaf.magnitude, u64(40))
	testing.expect_value(t, hidden.magnitude, u64(4))
	testing.expect_value(t, parent.direction, Direction.Grew)
	sum := parent.magnitude + child.magnitude + leaf.magnitude + hidden.magnitude
	testing.expect(t, parent.magnitude != sum)
	testing.expect(t, child.magnitude != sum)
	testing.expect(t, leaf.magnitude != sum)
}

@(test)
an_empty_complete_pair_is_an_empty_report :: proc(t: ^testing.T) {
	report := compare(sample(WEEK.earliest, nil), sample(WEEK.latest, nil), WEEK, 10, KEPT_MIN)
	defer destroy(&report)

	testing.expect_value(t, report.status, Status.Complete)
	testing.expect(t, report.complete)
	testing.expect(t, report.period.exact)
	testing.expect_value(t, len(report.rows), 0)
	testing.expect_value(t, len(report.unknown), 0)
	testing.expect_value(t, report.omitted, 0)

	absent := compare(Sample{}, Sample{}, WEEK, 10, KEPT_MIN)
	defer destroy(&absent)

	testing.expect_value(t, absent.status, Status.Unusable)
	testing.expect(t, !absent.complete)
	testing.expect_value(t, len(absent.rows), 0)
}

@(test)
extremes_of_u64_do_not_wrap :: proc(t: ^testing.T) {
	top := max(u64)
	baseline := sample(
		WEEK.earliest,
		[]Reading{dir("up", 0), dir("down", top), dir("held", top), dir("step", 1)},
	)
	current := sample(
		WEEK.latest,
		[]Reading{dir("up", top), dir("down", 0), dir("held", top), dir("step", top)},
	)
	report := compare(baseline, current, WEEK, 10, KEPT_MIN)
	defer destroy(&report)

	testing.expect_value(t, report.status, Status.Complete)
	testing.expect_value(t, len(report.rows), 4)

	up, up_ok := ranked(report, "up")
	testing.expect(t, up_ok)
	testing.expect_value(t, up.direction, Direction.Grew)
	testing.expect_value(t, up.magnitude, top)
	testing.expect_value(t, up.before, u64(0))
	testing.expect_value(t, up.after, top)

	step, step_ok := ranked(report, "step")
	testing.expect(t, step_ok)
	testing.expect_value(t, step.direction, Direction.Grew)
	testing.expect_value(t, step.magnitude, top - 1)

	held, held_ok := ranked(report, "held")
	testing.expect(t, held_ok)
	testing.expect_value(t, held.direction, Direction.Unchanged)
	testing.expect_value(t, held.magnitude, u64(0))

	down, down_ok := ranked(report, "down")
	testing.expect(t, down_ok)
	testing.expect_value(t, down.direction, Direction.Shrank)
	testing.expect_value(t, down.magnitude, top)

	testing.expect_value(t, report.rows[0].path, "up")
	testing.expect_value(t, report.rows[1].path, "step")
	testing.expect_value(t, report.rows[2].path, "held")
	testing.expect_value(t, report.rows[3].path, "down")
}

@(test)
a_ranked_path_is_owned_and_keeps_unusual_bytes :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)

	context.allocator = mem.tracking_allocator(&track)

	raw := make([]byte, 3)
	raw[0] = 0xff
	raw[1] = 0x00
	raw[2] = 0xfe
	path := string(raw)
	report := compare(
		sample(WEEK.earliest, []Reading{dir(path, 2)}),
		sample(WEEK.latest, []Reading{dir(path, 5)}),
		WEEK,
		10,
		KEPT_MIN,
	)
	delete(raw)
	defer destroy(&report)

	testing.expect_value(t, len(report.rows), 1)
	testing.expect_value(t, len(report.rows[0].path), 3)
	testing.expect_value(t, report.rows[0].path[0], u8(0xff))
	testing.expect_value(t, report.rows[0].path[1], u8(0x00))
	testing.expect_value(t, report.rows[0].path[2], u8(0xfe))
	testing.expect_value(t, report.rows[0].direction, Direction.Grew)
	testing.expect_value(t, report.rows[0].magnitude, u64(3))
	destroy(&report)
	testing.expect_value(t, len(track.allocation_map), 0)
}
