package leita_cli

import "base:runtime"

import "core:fmt"
import jm_path "jm:path"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

import "jm:http/loopback"

import "../faults"
import "../history"
import "../monitor"
import "../scan"
import "../schedule"
import "../settings"
import "../webhook"

// A test's machine: a data folder of its own, a place to watch in it, and a
// scheduler that records what it is asked rather than doing it.
// Package-private so the transfer and webhook tests in this package can use it.
@(private)
Monitor_Bench :: struct {
	dir:      string,
	place:    string,
	c:        Monitor_Context,
	commands: [dynamic]string,
	refuse:   string, // a scheduler command that starts with this fails
	active:   bool, // the timer is in systemd, including after its file is deleted
	out:      strings.Builder,
	shown:    [dynamic]string, // each notification's body
}

@(private = "file")
monitor_record_notification :: proc(argv: []string, user: rawptr) -> bool {
	b := (^Monitor_Bench)(user)
	append(&b.shown, strings.clone(argv[len(argv) - 1], context.temp_allocator))
	return true
}

@(private)
monitor_join :: proc(parts: ..string) -> string {
	path, _ := filepath.join(parts, context.temp_allocator)
	return path
}

@(private = "file")
monitor_record_command :: proc(argv: []string, user: rawptr) -> schedule.Outcome {
	b := (^Monitor_Bench)(user)
	line := strings.join(argv, " ", context.temp_allocator)
	append(&b.commands, line)
	if b.refuse != "" && strings.has_prefix(line, b.refuse) {
		return {err = "refused"}
	}
	// enable is not a substring of disable. is-active is how installed asks
	// once the unit file is gone, and it is active only after enable --now.
	if strings.contains(line, "enable --now") {
		b.active = true
	} else if strings.contains(line, "disable --now") {
		if !b.active {
			return {err = "Failed to disable unit: Unit leita-monitor.timer does not exist"}
		}
		b.active = false
	} else if strings.contains(line, "is-active") {
		if !b.active {
			return {err = "inactive"}
		}
	}
	return {ok = true}
}

@(private)
monitor_bench_open :: proc(t: ^testing.T, b: ^Monitor_Bench) {
	dir, err := jm_path.make_directory_temp("", "leita-monitor-*", context.temp_allocator)
	testing.expect(t, err == nil)
	b.dir = dir
	b.place = monitor_join(dir, "watched")
	testing.expect(t, os.make_directory_all(monitor_join(b.place, "photos")) == nil)
	write_payload(t, monitor_join(b.place, "photos", "big.raw"), 2 << 20)
	// The binary the scheduler is to run, which list looks for.
	testing.expect(t, os.make_directory_all(monitor_join(dir, "bin")) == nil)
	testing.expect(t, os.write_entire_file(monitor_join(dir, "bin", "leita"), nil) == nil)
	kept := monitor_join(dir, "data", "history.db")
	b.commands = make([dynamic]string, context.temp_allocator)
	b.shown = make([dynamic]string, context.temp_allocator)
	b.out = strings.builder_make(context.temp_allocator)
	host := schedule.Host {
		run    = monitor_record_command,
		user   = b,
		system = .Systemd,
	}
	host.units = monitor_join(dir, "units")
	b.c = Monitor_Context {
		paths    = monitor.paths_beside(kept, context.temp_allocator),
		host     = host,
		argv     = slice.clone(
			[]string{monitor_join(dir, "bin", "leita"), "monitor", "run"},
			context.temp_allocator,
		),
		unlocked = true,
		now      = time.unix(1_800_000_000, 0),
		notify   = monitor_record_notification,
		user     = b,
		desktop  = .Freedesktop,
	}
}

// run_monitor runs the monitor command args, and returns its exit code and
// what it said.
@(private)
monitor_run_monitor :: proc(b: ^Monitor_Bench, args: ..string) -> (int, string) {
	stdio_shared()
	defer stdio_done()
	strings.builder_reset(&b.out)
	code := monitor_dispatch(b.c, args, strings.to_writer(&b.out))
	return code, strings.clone(strings.to_string(b.out), context.temp_allocator)
}

@(private = "file")
monitor_snapshot_count :: proc(t: ^testing.T, b: ^Monitor_Bench) -> int {
	hs: history.Store
	testing.expect(t, history.open(&hs, b.c.paths.history) == nil)
	defer history.close(&hs)
	// History keeps the place as the scan names it. history.place_of is the
	// tree root, and scan.location returns that path. The watched path can
	// be another spelling of the same directory.
	given := monitor.place_of(b.place)
	target, _, err := scan.resolve(given)
	testing.expect_value(t, err, scan.Error.None)
	if err != nil {
		return 0
	}
	defer scan.target_destroy(&target)
	place := scan.location(target, context.temp_allocator)
	snaps, _ := history.list(&hs, place)
	return len(snaps)
}

@(test)
monitor_help_is_plain_unless_a_person_is_watching :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)

	code, out := monitor_run_monitor(&b, "-h")
	testing.expect_value(t, code, 0)
	testing.expect_value(t, out, MONITOR_USAGE)
	code, out = monitor_run_monitor(&b, "add")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.has_prefix(out, "error: "), out)
	testing.expect(t, strings.has_suffix(out, "leita monitor -h lists what it takes\n"), out)

	b.c.style = {
		depth = .Three_Bit,
	}
	_, out = monitor_run_monitor(&b, "-h")
	testing.expect(t, strings.contains(out, "\x1b[1mWatch\x1b[0m"), "headings are bold")
	testing.expect(t, strings.contains(out, "\x1b[2mleita monitor\x1b[0m \x1b[1madd\x1b[0m"), out)
	_, out = monitor_run_monitor(&b, "bogus")
	testing.expect(t, strings.has_prefix(out, "\x1b[1merror:\x1b[0m no monitor command"), out)
}

@(test)
monitor_a_place_is_added_listed_and_removed :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)

	code, out := monitor_run_monitor(&b, "add", b.place, "--every", "hourly")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "watching "), out)
	testing.expect(t, strings.contains(out, "monitoring is off"), out)

	code, out = monitor_run_monitor(&b, "list")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "hourly\n  not scanned yet"), out)

	code, out = monitor_run_monitor(&b, "add", b.place, "--every", "fortnightly")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	code, out = monitor_run_monitor(&b, "add", monitor_join(b.dir, "missing"))
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "is not there"), out)

	code, out = monitor_run_monitor(&b, "remove", b.place)
	testing.expect_value(t, code, 0)
	code, out = monitor_run_monitor(&b, "remove", b.place)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "is not watched"), out)
}

@(test)
monitor_external_schedule_enables_runs_without_claiming_a_system_job :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	b.c.host.system = .External
	code, out := monitor_run_monitor(&b, "on")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "no scheduler entry was installed"), out)
	testing.expect(t, strings.contains(out, "crontab -e"), out)
	testing.expect(t, strings.contains(out, "0 * * * * "), out)
	testing.expect_value(t, len(b.commands), 0)
	code, out = monitor_run_monitor(&b, "list")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "external schedule is managed by you"), out)
	testing.expect(t, !strings.contains(out, "is missing"), out)
	code, out = monitor_run_monitor(&b, "off")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "remove any external cron entry yourself"), out)
	code, out = monitor_run_monitor(&b, "run")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "monitoring is off: nothing to do"), out)
	testing.expect_value(t, len(b.commands), 0)
}

@(test)
monitor_on_hands_the_monitor_to_the_scheduler_and_off_takes_it_back :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)

	code, out := monitor_run_monitor(&b, "on")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "monitoring is on"), out)
	testing.expect(t, strings.contains(out, "linger state is unknown"), out)
	testing.expect(t, schedule.installed(b.c.host))
	service, _ := os.read_entire_file(
		monitor_join(b.c.host.units, "leita-monitor.service"),
		context.temp_allocator,
	)
	// Spelt as systemd reads a word: a Windows temp folder's backslashes come
	// escaped and the path quoted.
	first := b.c.argv[0]
	exec := fmt.tprintf("ExecStart=%s monitor run\n", schedule.systemd_quote(first))
	testing.expect(t, strings.contains(string(service), exec), string(service))
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(t, strings.has_prefix(out, "monitoring is on, through the systemd"), out)

	// Started by another path, leita moves the entry to it and says so once.
	moved := monitor_join(b.dir, "bin", "leita2")
	testing.expect(t, os.write_entire_file(moved, nil) == nil)
	b.c.argv[0] = moved
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(
		t,
		strings.has_prefix(
			out,
			fmt.tprintf(
				"note: the systemd user timer leita-monitor.timer ran %s; it now runs %s\n" +
				"monitoring is on, through the systemd",
				first,
				moved,
			),
		),
		out,
	)
	testing.expect_value(t, schedule.program(b.c.host), moved)
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(t, strings.has_prefix(out, "monitoring is on, through"), "and not again")

	// The binary gone, list says which is missing rather than that all is well.
	testing.expect(t, os.remove(moved) == nil)
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(
		t,
		strings.has_prefix(
			out,
			fmt.tprintf(
				"monitoring is on, but the systemd user timer leita-monitor.timer runs %s, which is gone; leita monitor on puts it right\n",
				moved,
			),
		),
		out,
	)

	// The timer gone from systemd, list says so rather than that all is well.
	b.refuse = "systemctl --user is-enabled"
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(
		t,
		strings.has_prefix(
			out,
			"monitoring is on, but the systemd user timer leita-monitor.timer is missing; leita monitor on puts it back\n",
		),
		out,
	)
	b.refuse = ""

	code, out = monitor_run_monitor(&b, "off")
	testing.expect_value(t, code, 0)
	testing.expect(t, !schedule.installed(b.c.host))
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(t, strings.has_prefix(out, "monitoring is off"), out)
}

//review:ignore history-coupled-file command.odin already delegates list wording to how_read in monitor.odin; only the fallback expectation changes.
@(test)
monitor_a_run_scans_what_is_due_and_keeps_it_in_history :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	_, _ = monitor_run_monitor(&b, "add", b.place, "--every", "daily")

	code, out := monitor_run_monitor(&b, "run")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "monitoring is off"), out)
	testing.expect_value(t, monitor_snapshot_count(t, &b), 0)

	_, _ = monitor_run_monitor(&b, "on")
	code, out = monitor_run_monitor(&b, "run")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "2.1 MB"), out)
	testing.expect_value(t, monitor_snapshot_count(t, &b), 1)

	// Not due again within the day, unless every place is asked for.
	b.c.now = time.time_add(b.c.now, 3 * time.Hour)
	_, out = monitor_run_monitor(&b, "run")
	testing.expect_value(t, out, "")
	testing.expect_value(t, monitor_snapshot_count(t, &b), 1)
	_, out = monitor_run_monitor(&b, "run", "--all")
	testing.expectf(t, monitor_snapshot_count(t, &b) == 2, "after --all: %s", out)
	b.c.now = time.time_add(b.c.now, 24 * time.Hour)
	_, out = monitor_run_monitor(&b, "run")
	testing.expectf(t, monitor_snapshot_count(t, &b) == 3, "a day later: %s", out)

	st: settings.Store
	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	defer settings.close(&st)
	runs, _ := settings.runs(&st, monitor.place_of(b.place), allocator = context.temp_allocator)
	testing.expect_value(t, len(runs), 3)
	testing.expect(t, runs[0].bytes >= 2 << 20)
	testing.expect_value(t, runs[0].problem, "")
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(t, strings.contains(out, "2.1 MB"), out)
	// A sharing-aware filesystem rereads because the baseline lacks extent ids;
	// elsewhere the last run says how much it read again from the first tree.
	if runs[0].updated {
		testing.expect(t, strings.contains(out, "read again since"), out)
	} else {
		when ODIN_OS == .FreeBSD {
			testing.expect_value(t, runs[0].why, "the system cannot say what changes in this place")
		} else {
			testing.expect(
				t,
				runs[0].why == "extent charges require a fresh walk" ||
				runs[0].why == "clone charges require a fresh walk",
				out,
			)
		}
		testing.expect(t, strings.contains(out, fmt.tprintf("read whole: %s", runs[0].why)), out)
	}

	// The first run read the place whole and kept it as the baseline the next
	// update from, named as the command line and the window name theirs; stopping
	// watching it keeps both the baseline and the history, which they share.
	testing.expect(t, !runs[2].updated)
	target, _, err := scan.resolve(b.place)
	testing.expect_value(t, err, scan.Error.None)
	defer scan.target_destroy(&target)
	baseline := history.baseline_path(
		b.c.paths.history,
		scan.location(target, context.temp_allocator),
		context.temp_allocator,
	)
	testing.expect(t, baseline != b.c.paths.history && baseline != b.place)
	when ODIN_OS == .FreeBSD {
		testing.expect(t, !os.exists(baseline), "a cursorless run must not keep a reusable baseline")
	} else {
		testing.expectf(t, os.exists(baseline), "no baseline at %s", baseline)
	}
	code, _ = monitor_run_monitor(&b, "remove", b.place)
	testing.expect_value(t, code, 0)
	when ODIN_OS == .FreeBSD {
		testing.expect(t, !os.exists(baseline), "removing a watch must not manufacture a baseline")
	} else {
		testing.expect(t, os.exists(baseline), "the baseline went with the place")
	}
	testing.expect_value(t, monitor_snapshot_count(t, &b), 3)
}

@(test)
monitor_a_place_that_cannot_be_scanned_fails_the_run_and_says_why :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	testing.expect(t, os.remove_all(b.place) == nil)

	code, out := monitor_run_monitor(&b, "run")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "failed: cannot scan"), out)
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(t, strings.contains(out, "failed: cannot scan"), out)
}

@(test)
monitor_monitoring_is_refused_once_the_trial_is_over_but_can_still_be_turned_off :: proc(
	t: ^testing.T,
) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	b.c.unlocked = false
	// unlocked alone is not an ended evaluation. Plant one, or a missing stamp
	// would begin on run, add and on.
	settings.trial_began(b.c.paths.history, time.time_add(b.c.now, -31 * 24 * time.Hour))
	for args in ([][]string{{"run"}, {"add", b.place}, {"on"}}) {
		code, out := monitor_run_monitor(&b, ..args)
		testing.expect_value(t, code, monitor.EXIT_FAILED)
		testing.expect(t, strings.contains(out, "30-day Pro evaluation"), out)
	}
	code, _ := monitor_run_monitor(&b, "off")
	testing.expect_value(t, code, 0)
	code, _ = monitor_run_monitor(&b, "list")
	testing.expect_value(t, code, 0)
}

// The trial is kept in settings.db as well as the first-use file, so deleting
// the file does not open monitoring again once the trial is over.
@(test)
monitor_monitoring_stays_locked_when_the_first_use_file_is_deleted :: proc(t: ^testing.T) {
	dir, err := jm_path.make_directory_temp("", "leita-trial-*", context.temp_allocator)
	testing.expect(t, err == nil)
	defer os.remove_all(dir)
	kept := monitor_join(dir, "data", "history.db")
	began := time.unix(1_800_000_000, 0)
	_, open, _ := monitor.licence_beside(kept, "", began)
	testing.expect(t, !open, "reading does not start the trial")
	testing.expect(t, !os.exists(monitor_join(dir, "data", "first-use")), "reading writes no first-use file")
	_, open, _ = monitor.licence_begin_evaluation(kept, "", began)
	testing.expect(t, open, "an explicit begin starts the trial")
	_, open, _ = monitor.licence_beside(kept, "", began)
	testing.expect(t, open, "and a later read finds it open")
	month := time.time_add(began, 31 * 24 * time.Hour)
	_, open, _ = monitor.licence_beside(kept, "", month)
	testing.expect(t, !open, "a month on, it is over")
	testing.expect(t, os.remove(monitor_join(dir, "data", "first-use")) == nil)
	_, open, _ = monitor.licence_beside(kept, "", month)
	testing.expect(t, !open, "deleting the file does not restart it")
	_, open, _ = monitor.licence_begin_evaluation(kept, "", month)
	testing.expect(t, !open, "and begin finds the ended start in the store, not none")
}

@(test)
monitor_an_alert_is_raised_once_until_it_goes_and_comes_back :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	// Less than 1000 PB free fires on any disk a test runs on, where a percent
	// used does not: a fresh tmpfs is under 1% used.
	_, _ = monitor_run_monitor(&b, "add", b.place, "--min-free", "1000PB")
	_, _ = monitor_run_monitor(&b, "on")

	_, out := monitor_run_monitor(&b, "run")
	testing.expect(t, strings.contains(out, "free, under the 1000.0 PB asked for."), out)
	testing.expect_value(t, len(b.shown), 1)
	if len(b.shown) == 1 {
		testing.expect(t, strings.contains(b.shown[0], "under the 1000.0 PB"), b.shown[0])
	}
	_, out = monitor_run_monitor(&b, "run", "--all")
	testing.expect(t, !strings.contains(out, "alert:"), out)
	testing.expect_value(t, len(b.shown), 1)

	_, _ = monitor_run_monitor(&b, "add", b.place) // no limits now
	_, _ = monitor_run_monitor(&b, "run", "--all")
	_, _ = monitor_run_monitor(&b, "add", b.place, "--min-free", "1000PB")
	_, out = monitor_run_monitor(&b, "run", "--all")
	testing.expect(t, strings.contains(out, "alert:"), out)
	testing.expect_value(t, len(b.shown), 2)

	_, out = monitor_run_monitor(&b, "list")
	testing.expect(t, strings.contains(out, "alerts on under 1000.0 PB free"), out)
	testing.expect_value(t, strings.count(out, "alert: The disk under"), 2)

	testing.expect(t, os.remove_all(b.place) == nil)
	_, out = monitor_run_monitor(&b, "run", "--all")
	testing.expect(t, strings.contains(out, "alert: The scan of"), out)
	_, out = monitor_run_monitor(&b, "run", "--all")
	testing.expect(t, !strings.contains(out, "alert:"), out)
	testing.expect_value(t, len(b.shown), 3)
}

@(test)
monitor_limits_are_checked_as_they_are_given :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	bad := [][]string {
		{"add", b.place, "--warn-used", "101"},
		{"add", b.place, "--fail-used", "-1"},
		{"add", b.place, "--min-free", "lots"},
		{"add", b.place, "--full-within", "-3"},
	}
	for args in bad {
		code, out := monitor_run_monitor(&b, ..args)
		testing.expectf(t, code == monitor.EXIT_FAILED, "%v: %s", args, out)
	}
	code, out := monitor_run_monitor(
		&b,
		"add",
		b.place,
		"--warn-used",
		"80",
		"--fail-used",
		"95",
		"--min-free",
		"20GB",
		"--full-within",
		"14",
		"--growth",
	)
	testing.expect_value(t, code, 0)
	_, out = monitor_run_monitor(&b, "list")
	testing.expect(
		t,
		strings.contains(
			out,
			"alerts on 80% used, 95% used (fail), under 20.0 GB free, full within 14 days, unusual growth",
		),
		out,
	)
}

// Monitor_Hook_Server is a webhook's server on this machine, keeping each body it was
// sent, and taking every one.
@(private = "file")
Monitor_Hook_Server :: struct {
	mutex:  sync.Mutex,
	bodies: [dynamic]string,
}

@(private = "file")
monitor_hook_receive :: proc(conn: ^loopback.Conn, req: loopback.Request) {
	s := (^Monitor_Hook_Server)(conn.server.user)
	{
		sync.guard(&s.mutex)
		append(&s.bodies, strings.clone(req.body, runtime.heap_allocator()))
	}
	loopback.send(conn, "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n")
}

// What the server has heard so far, copied under its lock: the handler appends
// on the server's thread, and the reply that follows is no ordering the thread
// sanitizer can see.
@(private = "file")
monitor_hook_heard :: proc(s: ^Monitor_Hook_Server) -> []string {
	sync.guard(&s.mutex)
	return slice.clone(s.bodies[:], context.temp_allocator)
}

// A webhook is added with a secret, tested, and sent each new alert with the
// scan's summary: the place named, the folder paths inside it only once they
// are allowed. Nothing goes anywhere before one is added.
@(test)
a_monitor_webhook_hears_each_new_alert_and_a_test :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	server: Monitor_Hook_Server
	server.bodies = make([dynamic]string, runtime.heap_allocator())
	defer {
		for body in server.bodies {
			delete(body, runtime.heap_allocator())
		}
		delete(server.bodies)
	}
	srv, ok := loopback.start(monitor_hook_receive, &server, runtime.heap_allocator())
	testing.expect(t, ok)
	defer loopback.stop(srv)
	b.c.post = webhook.post
	url := loopback.url(srv, "/leita")

	// Force a limit independent of how much this fresh filesystem has used.
	_, _ = monitor_run_monitor(&b, "add", b.place, "--min-free", "1000000TB")
	_, _ = monitor_run_monitor(&b, "on")
	_, out := monitor_run_monitor(&b, "run")
	testing.expect(t, !strings.contains(out, "webhooks:"), out)
	testing.expect_value(t, len(monitor_hook_heard(&server)), 0) // nothing is sent before a webhook is added

	code: int
	code, out = monitor_run_monitor(&b, "webhook", "add", "http://example.com/leita")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "not https"), out)
	code, out = monitor_run_monitor(&b, "webhook", "add", url)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "its secret, for checking X-Leita-Signature"), out)

	code, out = monitor_run_monitor(&b, "webhook", "test")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "took the test"), out)
	testing.expect_value(t, len(monitor_hook_heard(&server)), 1)

	// The alert fired last run, before the webhook: clear it, and raise it again.
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "run", "--all")
	_, _ = monitor_run_monitor(&b, "add", b.place, "--min-free", "1000000TB")
	_, out = monitor_run_monitor(&b, "run", "--all")
	testing.expect(t, strings.contains(out, "webhooks: 1 delivered"), out)
	heard := monitor_hook_heard(&server)
	testing.expect_value(t, len(heard), 2)
	if len(heard) == 2 {
		body := heard[1]
		testing.expect(t, strings.contains(body, `"event": "low_free"`), body)
		testing.expect(t, strings.contains(body, `"schema": "leita.report/1"`), body)
		testing.expect(t, strings.contains(body, `"largest_directories": []`), body)
		testing.expect(t, !strings.contains(body, "big.raw"), "no path inside the place")
	}

	_, _ = monitor_run_monitor(&b, "webhook", "add", url, "--paths")
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "run", "--all")
	_, _ = monitor_run_monitor(&b, "add", b.place, "--min-free", "1000000TB")
	_, _ = monitor_run_monitor(&b, "run", "--all")
	heard = monitor_hook_heard(&server)
	testing.expect_value(t, len(heard), 3)
	if len(heard) == 3 {
		testing.expect(t, strings.contains(heard[2], "big.raw"), "paths, once allowed")
	}

	_, out = monitor_run_monitor(&b, "webhook", "list")
	testing.expect(t, strings.contains(out, "last delivered"), out)
	code, _ = monitor_run_monitor(&b, "webhook", "remove", url)
	testing.expect_value(t, code, 0)
	_, out = monitor_run_monitor(&b, "webhook", "list")
	testing.expect(t, strings.contains(out, "nothing is sent anywhere"), out)
}

// A restored readable settings file must not let a diagnostic command heal
// timers, or let a scheduled run send alerts whose state cannot be saved.
when ODIN_OS != .Windows {
	@(private = "file")
	monitor_capacity_post :: proc(_: string, _: []string, _: string, user: rawptr) -> (int, string) {
		count := cast(^int)user
		count^ += 1
		return 204, ""
	}

	@(test)
	read_only_monitor_settings_preserve_diagnosis_without_external_actions :: proc(t: ^testing.T) {
		if os.get_euid() == 0 {
			return // root bypasses the fixture's ordinary permission denial
		}
		b: Monitor_Bench
		monitor_bench_open(t, &b)
		defer os.remove_all(b.dir)
		code, _ := monitor_run_monitor(&b, "add", b.place, "--min-free", "1000PB")
		testing.expect_value(t, code, 0)
		code, _ = monitor_run_monitor(&b, "on")
		testing.expect_value(t, code, 0)
		url := "http://127.0.0.1:12345/capacity-test"
		code, _ = monitor_run_monitor(&b, "webhook", "add", url)
		testing.expect_value(t, code, 0)
		st: settings.Store
		testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
		testing.expect_value(t, webhook.queue_test(&st, 1, time.to_unix_seconds(b.c.now)), "")
		settings.close(&st)
		// A previous monitor run leaves this file in place. Locking an
		// existing file can still succeed when its directory cannot grow.
		testing.expect(t, os.write_entire_file(b.c.paths.lock, nil) == nil)
		original := read_file(t, b.c.paths.settings)
		data := filepath.dir(b.c.paths.settings)
		testing.expect(t, os.change_mode(data, {.Read_User, .Execute_User}) == nil)
		defer os.change_mode(data, {.Read_User, .Write_User, .Execute_User})
		open_err := settings.open(&st, b.c.paths.settings)
		if !testing.expectf(t, open_err == nil, "%s", history.describe(open_err)) {
			return
		}
		if !testing.expect(t, st.read_only) {
			settings.close(&st)
			return
		}
		reason := st.read_only_reason
		settings.close(&st)
		b.c.argv[0] = monitor_join(b.dir, "bin", "moved-leita") // would trigger scheduler healing
		clear(&b.commands)
		posts := 0
		b.c.post, b.c.posted = monitor_capacity_post, &posts

		out: string
		code, out = monitor_run_monitor(&b, "list")
		testing.expect_value(t, code, 0)
		testing.expect(t, strings.contains(out, b.place) && strings.contains(out, reason), out)
		testing.expect(t, strings.contains(out, "paused"), out)
		code, out = monitor_run_monitor(&b, "webhook", "list")
		testing.expect_value(t, code, 0)
		testing.expect(t, strings.contains(out, "http://127.0.0.1:12345"), out)
		testing.expect(t, !strings.contains(out, "capacity-test"), out)
		testing.expect(t, !strings.contains(out, "secret"), out)
		for args in ([][]string{{"on"}, {"off"}, {"add", b.place}, {"remove", b.place}, {"webhook", "add", url}, {"webhook", "remove", url}, {"webhook", "test"}, {"run", "--all"}}) {
			code, out = monitor_run_monitor(&b, ..args)
			testing.expect_value(t, code, monitor.EXIT_FAILED)
			testing.expectf(t, strings.contains(out, reason), "%v: %s", args, out)
		}
		testing.expect_value(t, len(b.commands), 0)
		testing.expect_value(t, len(b.shown), 0)
		testing.expect_value(t, posts, 0)
		testing.expect_value(t, read_file(t, b.c.paths.lock), "")
		testing.expect(t, !os.exists(b.c.paths.history), "the refused run did not scan or save history")
		testing.expect_value(t, read_file(t, b.c.paths.settings), original)
	}
}

// The full monitor command path, using only each test's data directory and
// fake scheduler. No node_exporter installation or host schedule is changed.
@(test)
monitor_metrics_is_opt_in_and_off_and_inspection_stay_free :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	code, out := monitor_run_monitor(&b, "add", b.place)
	testing.expect_value(t, code, 0)
	code, _ = monitor_run_monitor(&b, "on")
	testing.expect_value(t, code, 0)
	code, _ = monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	testing.expect(t, !os.exists(path), "disabled by default")
	code, _ = monitor_run_monitor(&b, "metrics", path)
	testing.expect_value(t, code, 0)
	testing.expect(t, !os.exists(path), "configuration must not write an output file")
	b.c.unlocked = false
	// The runs below mean the evaluation is over. A missing stamp would begin.
	settings.trial_began(b.c.paths.history, time.time_add(b.c.now, -31 * 24 * time.Hour))
	code, out = monitor_run_monitor(&b, "metrics")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, path), out)
	code, _ = monitor_run_monitor(&b, "metrics", monitor_join(b.dir, "other.prom"))
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	code, _ = monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, !os.exists(path), "a locked run must not write output")
	code, _ = monitor_run_monitor(&b, "metrics", "off")
	testing.expect_value(t, code, 0)
	b.c.unlocked = true
	code, _ = monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	testing.expect(t, !os.exists(path), "disabled output stays absent")
	code, _ = monitor_run_monitor(&b, "metrics", "bad.txt")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
}

@(test)
monitor_metrics_keeps_not_due_times_and_reports_a_failed_place :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	_, _ = monitor_run_monitor(&b, "metrics", path)
	code, out := monitor_run_monitor(&b, "run")
	testing.expect_value(t, code, 0)
	testing.expect(t, !strings.contains(out, "error: metrics:"), out)
	first, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect(t, strings.contains(string(first), "leita_monitor_scan_measurement_known{place="), string(first))
	b.c.now = time.time_add(b.c.now, 3600 * time.Second)
	code, _ = monitor_run_monitor(&b, "run")
	testing.expect_value(t, code, 0)
	not_due, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, strings.contains(string(not_due), "} 1800000000\n"), string(not_due))
	testing.expect(t, strings.contains(string(not_due), "leita_metrics_generated_timestamp_seconds 1800003600\n"), string(not_due))
	testing.expect(t, strings.contains(string(not_due), "leita_monitor_scan_charged_bytes{place="), string(not_due))
	testing.expect_value(t, os.remove_all(b.place), nil)
	code, out = monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	failed, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, strings.contains(string(failed), "leita_monitor_scan_success{place="), string(failed))
	testing.expect(t, !strings.contains(string(failed), "leita_monitor_scan_charged_bytes{place="), "failed attempt must remove old quantities")
	testing.expect(t, strings.contains(string(failed), "} 1800000000\n"), "last success stays at the original scan")
}

@(test)
monitor_metrics_output_failure_is_visible_without_losing_the_scan :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	_, _ = monitor_run_monitor(&b, "metrics", path)
	testing.expect_value(t, os.write_entire_file(path, string("old_metric 1\n")), nil)
	faults.arm({op = .Rename, fault = .Denied, path = "leita.prom.partial-"})
	code, out := monitor_run_monitor(&b, "run", "--all")
	faults.disarm()
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "error: metrics: cannot replace metrics file"), out)
	testing.expect_value(t, monitor_snapshot_count(t, &b), 1)
	raw, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(raw), "old_metric 1\n")
	_, _ = monitor_run_monitor(&b, "off")
	code, _ = monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	raw, _ = os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(raw), "old_metric 1\n")
}

@(test)
monitor_metrics_invalid_cache_does_not_stop_ordinary_scanning :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	_, _ = monitor_run_monitor(&b, "metrics", path)
	st: settings.Store
	testing.expect_value(t, settings.open(&st, b.c.paths.settings), nil)
	testing.expect_value(t, settings.set(&st, "monitor_metrics_state", `{"version":99,"samples":[]}`), nil)
	settings.close(&st)
	testing.expect_value(t, os.write_entire_file(path, string("old_metric 1\n")), nil)
	code, out := monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "unsupported version"), out)
	testing.expect_value(t, monitor_snapshot_count(t, &b), 1)
	raw, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(raw), "old_metric 1\n")
}

@(test)
monitor_metrics_bounds_directory_series_to_two_levels :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	for i in 0 ..< 15 {
		dir := monitor_join(b.place, fmt.tprintf("folder-%02d", i), "second", "deep-third")
		testing.expect_value(t, os.make_directory_all(dir), nil)
		write_payload(t, monitor_join(dir, "data"), 4096 + i * 4096)
	}
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	_, _ = monitor_run_monitor(&b, "metrics", path)
	code, out := monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	testing.expect(t, !strings.contains(out, "error: metrics:"), out)
	raw, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, err, nil)
	count := 0
	for line in strings.split_lines(string(raw), context.temp_allocator) {
		if strings.has_prefix(line, "leita_monitor_directory_charged_bytes{") {
			count += 1
			testing.expect(t, !strings.contains(line, "deep-third"), "third-level folders are not individual metric series")
		}
	}
	testing.expect_value(t, count, monitor.METRICS_DIRECTORY_LIMIT)
	testing.expect(t, strings.contains(string(raw), "leita_monitor_directories_omitted{place="), string(raw))
}

@(test)
monitor_metrics_does_not_reuse_a_same_second_run :: proc(t: ^testing.T) {
	for fail in ([]bool{false, true}) {
		b: Monitor_Bench
		monitor_bench_open(t, &b)
		defer os.remove_all(b.dir)
		path := monitor_join(b.dir, "leita.prom")
		_, _ = monitor_run_monitor(&b, "add", b.place)
		_, _ = monitor_run_monitor(&b, "on")
		_, _ = monitor_run_monitor(&b, "metrics", path)
		code, _ := monitor_run_monitor(&b, "run", "--all")
		testing.expect_value(t, code, 0)
		_, _ = monitor_run_monitor(&b, "metrics", "off")
		if fail {
			testing.expect_value(t, os.remove_all(b.place), nil)
		} else { write_payload(t, monitor_join(b.place, "new.bin"), 3 << 20) }
		code, _ = monitor_run_monitor(&b, "run", "--all")
		testing.expect_value(t, code, monitor.EXIT_FAILED if fail else 0)
		_, _ = monitor_run_monitor(&b, "metrics", path)
		out: string
		code, out = monitor_run_monitor(&b, "run")
		testing.expect_value(t, code, 0)
		raw, err := os.read_entire_file(path, context.temp_allocator)
		testing.expect_value(t, err, nil)
		testing.expect(t, !strings.contains(string(raw), "leita_monitor_scan_charged_bytes{place="), "a different run in the same second has no cached quantity")
		testing.expect(t, !strings.contains(out, "error: metrics:"), out)
	}
}

@(test)
monitor_metrics_clock_rollback_keeps_the_newest_inserted_attempt :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	_, _ = monitor_run_monitor(&b, "metrics", path)
	code, _ := monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	b.c.now = time.unix(1799999900, 0)
	code, _ = monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	code, _ = monitor_run_monitor(&b, "run")
	testing.expect_value(t, code, 0)
	raw, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, err, nil)
	for line in strings.split_lines(string(raw), context.temp_allocator) {
		if strings.has_prefix(line, "leita_monitor_last_attempt_timestamp_seconds{") {
			testing.expect(t, strings.has_suffix(line, " 1799999900"), line)
		}
	}
	testing.expect(t, strings.contains(string(raw), "leita_monitor_scan_charged_bytes{place="), "the newest capture survives republishing")
}

@(test)
monitor_metrics_identifies_a_synthetic_scan :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	_, _ = monitor_run_monitor(&b, "metrics", path)
	b.c.made_up = 0
	code, out := monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	testing.expect(t, !strings.contains(out, "error: metrics:"), out)
	raw, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, err, nil)
	for line in strings.split_lines(string(raw), context.temp_allocator) {
		if strings.has_prefix(line, "leita_monitor_scan_synthetic{") { testing.expect(t, strings.has_suffix(line, " 1"), line) }
	}
}

@(test)
monitor_metrics_keeps_a_rollback_attempt_when_history_is_full :: proc(t: ^testing.T) {
	for fail in ([]bool{false, true}) {
		b: Monitor_Bench
		monitor_bench_open(t, &b)
		defer os.remove_all(b.dir)
		path := monitor_join(b.dir, "leita.prom")
		_, _ = monitor_run_monitor(&b, "add", b.place)
		_, _ = monitor_run_monitor(&b, "on")
		_, _ = monitor_run_monitor(&b, "metrics", path)
		st: settings.Store
		testing.expect_value(t, settings.open(&st, b.c.paths.settings), nil)
		for i in 0 ..< settings.RUNS_KEPT {
			_, err := settings.record(&st, {place = monitor.place_of(b.place), started = 1_800_000_100 + i64(i), bytes = 1})
			testing.expect_value(t, err, nil)
		}
		settings.close(&st)
		if fail { testing.expect_value(t, os.remove_all(b.place), nil) }
		code, _ := monitor_run_monitor(&b, "run", "--all")
		testing.expect_value(t, code, monitor.EXIT_FAILED if fail else 0)
		// Scheduling still sees the greatest wall-clock time and stands aside.
		// Metrics must preserve the newer inserted outcome instead of reverting.
		b.c.now = time.unix(1_800_000_060, 0)
		out: string
		code, out = monitor_run_monitor(&b, "run")
		testing.expect_value(t, code, 0)
		testing.expect(t, !strings.contains(out, "error: metrics:"), out)
		raw, err := os.read_entire_file(path, context.temp_allocator)
		testing.expect_value(t, err, nil)
		attempts := 0
		for line in strings.split_lines(string(raw), context.temp_allocator) {
			if strings.has_prefix(line, "leita_monitor_last_attempt_timestamp_seconds{") {
				attempts += 1
				testing.expect(t, strings.has_suffix(line, " 1800000000"), line)
			}
			if strings.has_prefix(line, "leita_monitor_scan_success{") {
				testing.expect(t, strings.has_suffix(line, " 0" if fail else " 1"), line)
			}
		}
		testing.expect_value(t, attempts, 1)
		testing.expect_value(t, strings.contains(string(raw), "leita_monitor_scan_charged_bytes{place="), !fail)
	}
}

@(test)
monitor_metrics_config_refuses_a_running_monitor_without_changing_state :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)
	path := monitor_join(b.dir, "leita.prom")
	other := monitor_join(b.dir, "other.prom")
	_, _ = monitor_run_monitor(&b, "add", b.place)
	_, _ = monitor_run_monitor(&b, "on")
	_, _ = monitor_run_monitor(&b, "metrics", path)
	code, _ := monitor_run_monitor(&b, "run", "--all")
	testing.expect_value(t, code, 0)
	before, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, err, nil)
	st: settings.Store
	testing.expect_value(t, settings.open(&st, b.c.paths.settings), nil)
	configured, _ := settings.get(&st, monitor.METRICS_PATH_KEY, context.temp_allocator)
	cached, _ := settings.get(&st, "monitor_metrics_state", context.temp_allocator)
	settings.close(&st)
	l, taken := monitor.lock(b.c.paths.lock)
	testing.expect_value(t, taken, monitor.Lock_Result.Taken)
	out: string
	code, out = monitor_run_monitor(&b, "metrics", other)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "monitoring run is in progress"), out)
	b.c.unlocked = false
	code, out = monitor_run_monitor(&b, "metrics", "off")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "monitoring run is in progress"), out)
	code, out = monitor_run_monitor(&b, "metrics")
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, path), out)
	testing.expect_value(t, settings.open(&st, b.c.paths.settings), nil)
	kept_path, _ := settings.get(&st, monitor.METRICS_PATH_KEY, context.temp_allocator)
	kept_cache, _ := settings.get(&st, "monitor_metrics_state", context.temp_allocator)
	settings.close(&st)
	testing.expect_value(t, kept_path, configured)
	testing.expect_value(t, kept_cache, cached)
	raw, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(raw), string(before))
	testing.expect(t, !os.exists(other))
	monitor.unlock(&l)
	code, _ = monitor_run_monitor(&b, "metrics", "off")
	testing.expect_value(t, code, 0)
}
