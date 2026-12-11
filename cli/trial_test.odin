package leita_cli

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import jm_path "jm:path"
import "jm:sqlite3"

import "../history"
import "../licence"
import "../report"
import "../scan"
import "../settings"

// scan is named only where a baseline is kept, which FreeBSD does not do.
_ :: scan

// trial_capture runs one scan. locked is the Free gate. lock_note is whether
// an ended evaluation is named; a scan whose evaluation has not started passes
// false.
@(private)
trial_capture :: proc(
	t: ^testing.T,
	opt: Options,
	kept: string,
	locked, lock_note: bool,
) -> (
	code: int,
	out, err: string,
) {
	sync.rw_mutex_lock(&stdio_rw)
	defer sync.rw_mutex_unlock(&stdio_rw)

	dir, mk := jm_path.make_directory_temp("", "leita-trial-cap-*", context.temp_allocator)
	if !testing.expect(t, mk == nil, "no temp directory") {
		return
	}
	defer os.remove_all(dir)

	out_path := fmt.tprintf("%s/out", dir)
	err_path := fmt.tprintf("%s/err", dir)
	of, oerr := os.open(out_path, {.Write, .Create}, os.Permissions_Default_File)
	ef, eerr := os.open(err_path, {.Write, .Create}, os.Permissions_Default_File)
	if !testing.expect(t, oerr == nil && eerr == nil, "could not capture the scan") {
		return
	}

	saved_out, saved_err := os.stdout, os.stderr
	os.stdout, os.stderr = of, ef
	code = scan_and_say(opt, kept, "", locked, nil, lock_note)
	os.stdout, os.stderr = saved_out, saved_err
	os.close(of)
	os.close(ef)
	out = read_file(t, out_path)
	err = read_file(t, err_path)
	return
}

@(private)
trial_stamp :: proc(kept: string) -> (stamp, seen: string) {
	stamp = licence.path_beside(kept, context.temp_allocator, licence.FIRST_USE)
	seen, _ = filepath.join({filepath.dir(stamp), licence.TRIAL_SEEN}, context.temp_allocator)
	return
}

@(private)
trial_root :: proc(t: ^testing.T, name: string) -> (root, kept: string) {
	dir, err := jm_path.make_directory_temp(
		"",
		fmt.tprintf("leita-trial-%s-", name),
		context.temp_allocator,
	)
	testing.expect(t, err == nil, "no temp directory")
	root = dir
	kept, _ = filepath.join({root, "history", "history.db"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(fmt.tprintf("%s/note.txt", root), "hello") == nil)
	return
}

// An ordinary scan, a repeat of it, a baseline and a CSV do not start the
// evaluation, and do not say that it has ended. An already-entitled scan still
// compares without --compare and without a stamp.
@(test)
a_free_scan_does_not_start_the_evaluation :: proc(t: ^testing.T) {
	root, kept := trial_root(t, "free")
	defer os.remove_all(root)

	stamp, seen := trial_stamp(kept)

	code, out, err := trial_capture(t, {target = root}, kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(t, strings.contains(out, "the first scan of this place kept"), out)
	testing.expect(t, !strings.contains(err, "evaluation has ended"), err)
	testing.expect(t, !os.exists(stamp) && !os.exists(seen), "a scan writes no evaluation")

	when ODIN_OS == .Linux || ODIN_OS == .Darwin || ODIN_OS == .Windows {
		target, _, resolve_err := scan.resolve(root)
		testing.expect_value(t, resolve_err, scan.Error.None)
		place := scan.location(target, context.temp_allocator)
		baseline := history.baseline_path(kept, place, context.temp_allocator)
		scan.target_destroy(&target)
		testing.expect(t, os.exists(baseline), "the baseline was not kept")
		testing.expect(t, !os.exists(stamp), "keeping a baseline writes no evaluation")
	}

	code, out, err = trial_capture(t, {target = root}, kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(t, strings.contains(out, "an earlier scan of this place is saved"), out)
	testing.expect(t, strings.contains(out, "not compared"), out)
	testing.expect(t, !strings.contains(err, "evaluation has ended"), err)
	testing.expect(t, !os.exists(stamp) && !os.exists(seen), "a repeat writes no evaluation")

	csv := fmt.tprintf("%s/now.csv", root)
	code, _, err = trial_capture(t, {target = root, report = csv}, kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	table := read_file(t, csv)
	testing.expect(t, strings.contains(table, report.EARLIER_KEPT), table)
	testing.expect(t, strings.contains(table, report.FREE_EXPORT), table)
	testing.expect(t, !strings.contains(table, report.NONE_EARLIER), table)
	testing.expect(t, !os.exists(stamp), "a csv writes no evaluation")

	// Help and status do not stamp either.
	b := strings.builder_make(context.temp_allocator)
	now := time.unix(1_800_000_000, 0)
	testing.expect_value(
		t,
		licence_dispatch({kept = kept, now = now}, []string{"-h"}, strings.to_writer(&b)),
		EXIT_OK,
	)
	testing.expect_value(
		t,
		licence_dispatch({kept = kept, now = now}, nil, strings.to_writer(&b)),
		EXIT_OK,
	)
	testing.expect(
		t,
		strings.contains(strings.to_string(b), "has not started"),
		strings.to_string(b),
	)
	testing.expect(t, !os.exists(stamp) && !os.exists(seen), "status and help write no evaluation")

	open_root, open_kept := trial_root(t, "open")
	defer os.remove_all(open_root)

	open_stamp, _ := trial_stamp(open_kept)
	code, _, _ = trial_capture(t, {target = open_root}, open_kept, false, false)
	code, out, _ = trial_capture(t, {target = open_root}, open_kept, false, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(t, strings.contains(out, "since "), out)
	testing.expect(t, !strings.contains(out, "not compared"), out)
	testing.expect(t, !os.exists(open_stamp), "an entitled comparison writes no evaluation")
}

// --compare with nothing to read does not start the evaluation. With a
// readable earlier scan it starts once, and asking again does not move it.
// A PDF starts it after the format is accepted. A bad flag and a CSV do not.
@(test)
compare_and_a_pro_report_start_a_missing_evaluation_once :: proc(t: ^testing.T) {
	root, kept := trial_root(t, "compare")
	defer os.remove_all(root)

	stamp, seen := trial_stamp(kept)

	code, out, _ := trial_capture(t, {target = root, compare = true}, kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(t, strings.contains(out, "the first scan of this place kept"), out)
	testing.expect(
		t,
		!os.exists(stamp) && !os.exists(seen),
		"--compare with nothing earlier does not stamp",
	)

	code, out, _ = trial_capture(t, {target = root, compare = true}, kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(t, strings.contains(out, "since "), out)
	body := read_file(t, stamp)
	testing.expect(t, len(body) > 1, "a useful --compare starts the evaluation")
	testing.expect(t, os.exists(seen), "the evaluation records the clock it was read at")

	// A start an hour earlier than the one just written. A run that restarted
	// the evaluation would write the clock again over it.
	began, _ := strconv.parse_i64(strings.trim_space(body))
	earlier := fmt.tprintf("%d\n", began - 3600)
	testing.expect(t, os.write_entire_file(stamp, earlier) == nil)
	code, _, _ = trial_capture(t, {target = root, compare = true}, kept, true, false)
	testing.expect_value(t, read_file(t, stamp), earlier)

	fresh, fresh_kept := trial_root(t, "flags")
	defer os.remove_all(fresh)

	fresh_stamp, _ := trial_stamp(fresh_kept)
	err: string
	code, _, err = trial_capture(
		t,
		{target = fresh, report = fmt.tprintf("%s/r.pdf", fresh), paper = "poster"},
		fresh_kept,
		true,
		false,
	)
	testing.expect_value(t, code, EXIT_ERROR)
	testing.expect(t, strings.contains(err, "paper"), err)
	testing.expect(t, !os.exists(fresh_stamp), "a rejected report writes no evaluation")

	html := fmt.tprintf("%s/r.html", fresh)
	code, _, _ = trial_capture(t, {target = fresh, report = html}, fresh_kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(
		t,
		strings.has_prefix(read_file(t, html), "<!doctype html>"),
		"the html report was not written",
	)
	testing.expect(t, os.exists(fresh_stamp), "a pdf or html report starts the evaluation")

	csv_root, csv_kept := trial_root(t, "csv")
	defer os.remove_all(csv_root)

	csv_stamp, _ := trial_stamp(csv_kept)
	json_path := fmt.tprintf("%s/r.json", csv_root)
	code, _, _ = trial_capture(t, {target = csv_root, report = json_path}, csv_kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(
		t,
		strings.contains(read_file(t, json_path), report.FREE_EXPORT),
		"the json report was not written",
	)
	testing.expect(t, !os.exists(csv_stamp), "json writes no evaluation")
}

// A snapshot row that will not load is not "no earlier scan". The current
// Free report is still written.
@(test)
a_corrupt_earlier_snapshot_is_not_reported_as_none :: proc(t: ^testing.T) {
	root, kept := trial_root(t, "corrupt")
	defer os.remove_all(root)

	stamp, _ := trial_stamp(kept)
	code, _, _ := trial_capture(t, {target = root}, kept, true, false)
	testing.expect_value(t, code, EXIT_OK)

	st: history.Store
	testing.expect(t, history.open(&st, kept) == nil)
	testing.expect(t, sqlite3.exec(st.db, "DROP TABLE entry") == nil)
	testing.expect(t, sqlite3.exec(st.db, "CREATE TABLE entry(snapshot INTEGER)") == nil)
	history.close(&st)

	csv := fmt.tprintf("%s/now.csv", root)
	out, err: string
	code, out, err = trial_capture(t, {target = root, report = csv}, kept, true, false)
	testing.expect_value(t, code, EXIT_OK)
	testing.expect(t, strings.contains(out, "could not be read"), out)
	testing.expect(t, !strings.contains(out, "the first scan of this place kept"), out)
	testing.expect(t, !strings.contains(out, "no earlier scan"), out)
	testing.expect(t, !strings.contains(err, "no earlier scan"), err)
	table := read_file(t, csv)
	testing.expect(t, strings.contains(table, "note.txt"), table)
	testing.expect(t, strings.contains(table, report.EARLIER_KEPT), table)
	testing.expect(t, !strings.contains(table, report.NONE_EARLIER), table)
	testing.expect(t, strings.contains(table, report.FREE_EXPORT), table)
	testing.expect(t, !os.exists(stamp), "reporting the gap writes no evaluation")
}

// list, off, remove, help, export and a run that will not scan do not start
// the evaluation. A valid add does, once. A run starts one only when
// monitoring is already on.
@(test)
monitor_free_commands_do_not_start_the_evaluation :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)

	b.c.unlocked = false
	stamp := monitor_join(filepath.dir(b.c.paths.history), "first-use")

	quiet := [][]string {
		{"list"},
		{"off"},
		{"remove", b.place},
		{"-h"},
		{"export", monitor_join(b.dir, "watches.json")},
		{"run"},
		{"add", "/no/such/leita-place"},
		{"metrics"},
		{"webhook", "list"},
	}
	for args in quiet {
		_, out := monitor_run_monitor(&b, ..args)
		testing.expectf(t, !os.exists(stamp), "%v started an evaluation: %s", args, out)
	}
	_, off := monitor_run_monitor(&b, "run")
	testing.expect(t, strings.contains(off, "monitoring is off"), off)
	testing.expect(t, !os.exists(stamp), "a run while off writes no evaluation")

	code, out := monitor_run_monitor(&b, "add", b.place)
	testing.expect_value(t, code, 0)
	testing.expect_value(t, read_file(t, stamp), "1800000000\n")
	before := read_file(t, stamp)
	code, _ = monitor_run_monitor(&b, "on")
	testing.expect_value(t, code, 0)
	testing.expect_value(t, read_file(t, stamp), before)

	fresh: Monitor_Bench
	monitor_bench_open(t, &fresh)
	defer os.remove_all(fresh.dir)

	fresh.c.unlocked = false
	fresh_stamp := monitor_join(filepath.dir(fresh.c.paths.history), "first-use")
	st: settings.Store
	testing.expect(t, settings.open(&st, fresh.c.paths.settings) == nil)
	testing.expect(t, settings.set_monitoring(&st, true) == nil)
	settings.close(&st)
	code, out = monitor_run_monitor(&fresh, "run")
	testing.expect_value(t, code, 0)
	testing.expect(t, os.exists(fresh_stamp), out)
	testing.expect_value(t, read_file(t, fresh_stamp), "1800000000\n")
}
