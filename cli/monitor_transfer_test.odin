package leita_cli

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

import "../monitor"
import "../settings"

@(private = "file")
transfer_dir :: proc(path: string) -> string {
	i := strings.last_index_any(path, `/\`)
	if i <= 0 {
		return path
	}
	return path[:i]
}

@(private = "file")
transfer_watches :: proc(t: ^testing.T, b: ^Monitor_Bench) -> []settings.Watch {
	st: settings.Store
	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	defer settings.close(&st)

	rows, err := settings.watches(&st, context.temp_allocator)
	testing.expect(t, err == nil)
	return rows
}

@(private = "file")
transfer_find :: proc(rows: []settings.Watch, place: string) -> (settings.Watch, bool) {
	canon := monitor.place_of(place)
	for row in rows {
		if row.place == canon {
			return row, true
		}
	}
	return {}, false
}

// transfer_place is monitor.place_of(path) escaped to sit inside a JSON string,
// so a Windows path's backslashes stay backslashes.
@(private = "file")
transfer_place :: proc(path: string) -> string {
	text, _ := strings.replace_all(monitor.place_of(path), `\`, `\\`, context.temp_allocator)
	text, _ = strings.replace_all(text, `"`, `\"`, context.temp_allocator)
	return text
}

@(private = "file")
transfer_write_doc :: proc(t: ^testing.T, path, body: string) {
	testing.expect(
		t,
		os.write_entire_file(path, transmute([]byte)body, {.Read_User, .Write_User}) == nil,
	)
}

@(private = "file")
transfer_doc :: proc(
	place, every: string,
	warn, fail: int,
	free: i64,
	within: int,
	growth: bool,
) -> string {
	text, _ := strings.replace_all(
		`{"schema":"leita.watches/1","watches":[{"place":"PLACE","every":"EVERY","warn_used":WARN,"fail_used":FAIL,"min_free":FREE,"full_within":WITHIN,"growth":GROWTH}]}`,
		"PLACE",
		place,
		context.temp_allocator,
	)
	text, _ = strings.replace_all(text, "EVERY", every, context.temp_allocator)
	text, _ = strings.replace_all(text, "WARN", fmt.tprintf("%d", warn), context.temp_allocator)
	text, _ = strings.replace_all(text, "FAIL", fmt.tprintf("%d", fail), context.temp_allocator)
	text, _ = strings.replace_all(text, "FREE", fmt.tprintf("%d", free), context.temp_allocator)
	text, _ = strings.replace_all(
		text,
		"WITHIN",
		fmt.tprintf("%d", within),
		context.temp_allocator,
	)
	text, _ = strings.replace_all(
		text,
		"GROWTH",
		"true" if growth else "false",
		context.temp_allocator,
	)
	return text
}

@(private = "file")
transfer_plant :: proc(t: ^testing.T, b: ^Monitor_Bench) {
	data := transfer_dir(b.c.paths.history)
	testing.expect(t, os.make_directory_all(data) == nil)
	mode := os.Permissions{.Read_User, .Write_User}
	testing.expect(
		t,
		os.write_entire_file(
			monitor_join(data, "first-use"),
			transmute([]byte)string("trial-clock-value"),
			mode,
		) ==
		nil,
	)
	testing.expect(
		t,
		os.write_entire_file(
			monitor_join(data, "licence-key"),
			transmute([]byte)string("receipt-key-secret"),
			mode,
		) ==
		nil,
	)
	testing.expect(
		t,
		os.write_entire_file(
			b.c.paths.licence,
			transmute([]byte)string("leita.signed-line-identity"),
			mode,
		) ==
		nil,
	)

	st: settings.Store
	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	defer settings.close(&st)

	testing.expect(
		t,
		settings.set(
			&st,
			monitor.METRICS_PATH_KEY,
			"/var/lib/leita-metrics-destination-secret.prom",
		) ==
		nil,
	)
	_, err := settings.hook_add(
		&st,
		"https://user:s3cret@hooks.example/tok_pathsecret?q=querys3cret",
		"hmac-SECRET-value",
		true,
		1,
	)
	testing.expect(t, err == nil)
}

@(private = "file")
transfer_stamp :: proc(b: ^Monitor_Bench) -> string {
	return monitor_join(transfer_dir(b.c.paths.history), "first-use")
}

@(private = "file")
transfer_bytes :: proc(path: string) -> string {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return ""
	}
	return string(data)
}

@(private = "file")
transfer_expect_unchanged :: proc(t: ^testing.T, b: ^Monitor_Bench) {
	data := transfer_dir(b.c.paths.history)
	testing.expect_value(t, transfer_bytes(monitor_join(data, "first-use")), "trial-clock-value")
	testing.expect_value(
		t,
		transfer_bytes(monitor_join(data, "licence-key")),
		"receipt-key-secret",
	)
	testing.expect_value(t, transfer_bytes(b.c.paths.licence), "leita.signed-line-identity")

	st: settings.Store
	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	defer settings.close(&st)

	metrics, ok := settings.get(&st, monitor.METRICS_PATH_KEY, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, metrics, "/var/lib/leita-metrics-destination-secret.prom")
	hooks, err := settings.hooks(&st, context.temp_allocator)
	testing.expect(t, err == nil)
	testing.expect_value(t, len(hooks), 1)
	if len(hooks) == 1 {
		testing.expect_value(t, hooks[0].secret, "hmac-SECRET-value")
		testing.expect(t, strings.contains(hooks[0].url, "querys3cret"))
	}
	testing.expect(t, !settings.monitoring(&st))
}

@(private)
TRANSFER_SECRETS := []string {
	"trial-clock-value",
	"receipt-key-secret",
	"leita.signed-line-identity",
	"metrics-destination-secret",
	"hmac-SECRET-value",
	"querys3cret",
	"tok_pathsecret",
	"s3cret",
	"https://",
}

@(test)
monitor_export_round_trip_omits_secrets_and_stays_private :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)

	transfer_plant(t, &b)
	other := monitor_join(b.dir, "coursework")
	testing.expect(t, os.make_directory(other) == nil)
	doc := monitor_join(b.dir, "watches.json")
	transfer_write_doc(
		t,
		doc,
		transfer_doc(transfer_place(b.place), "weekly", 80, 95, 20_000_000_000, 14, true),
	)
	before := len(b.commands)
	code, out := monitor_run_monitor(&b, "import", doc)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "imported 1 place"), out)
	testing.expect_value(t, len(b.commands), before)
	transfer_expect_unchanged(t, &b)

	rows := transfer_watches(t, &b)
	got, ok := transfer_find(rows, b.place)
	testing.expect(t, ok)
	if ok {
		testing.expect_value(t, got.every, settings.Frequency.Weekly)
		testing.expect_value(t, got.limits.warn_used, 80)
		testing.expect_value(t, got.limits.fail_used, 95)
		testing.expect_value(t, got.limits.min_free, u64(20_000_000_000))
		testing.expect_value(t, got.limits.full_within, 14)
		testing.expect(t, got.limits.growth)
	}
	added_at := got.added

	code, out = monitor_run_monitor(&b, "import", doc)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "imported nothing new"), out)
	again, _ := transfer_find(transfer_watches(t, &b), b.place)
	testing.expect_value(t, again.added, added_at)
	testing.expect_value(t, len(b.commands), before)

	out_path := monitor_join(b.dir, "out.json")
	b.c.unlocked = false
	code, out = monitor_run_monitor(&b, "export", out_path)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "wrote 1 place"), out)
	code, out = monitor_run_monitor(&b, "import", doc)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "scheduled scans need a licence"), out)
	testing.expect_value(t, len(transfer_watches(t, &b)), 1)
	b.c.unlocked = true

	exported := transfer_bytes(out_path)
	for secret in TRANSFER_SECRETS {
		testing.expectf(t, !strings.contains(exported, secret), "export contains %s", secret)
	}
	value, jerr := json.parse(
		transmute([]byte)exported,
		.JSON,
		parse_integers = true,
		allocator = context.temp_allocator,
	)
	testing.expect_value(t, jerr, json.Error.None)
	root, is_obj := value.(json.Object)
	testing.expect(t, is_obj)
	if is_obj {
		testing.expect_value(t, root["schema"].(json.String), TRANSFER_SCHEMA)
		list := root["watches"].(json.Array)
		testing.expect_value(t, len(list), 1)
		if len(list) == 1 {
			item := list[0].(json.Object)
			testing.expect_value(t, len(item), 7)
			testing.expect_value(t, item["place"].(json.String), monitor.place_of(b.place))
			testing.expect_value(t, item["every"].(json.String), "weekly")
			testing.expect_value(t, item["warn_used"].(json.Integer), i64(80))
			testing.expect_value(t, item["fail_used"].(json.Integer), i64(95))
			testing.expect_value(t, item["full_within"].(json.Integer), i64(14))
			testing.expect_value(t, item["min_free"].(json.Integer), i64(20_000_000_000))
			testing.expect_value(t, item["growth"].(json.Boolean), true)
		}
	}
	when ODIN_OS != .Windows {
		info, serr := os.stat(out_path, context.temp_allocator)
		testing.expect(t, serr == nil)
		testing.expect_value(
			t,
			info.mode & os.Permissions_All,
			os.Permissions{.Read_User, .Write_User},
		)
		target := monitor_join(b.dir, "do-not-touch")
		testing.expect(
			t,
			os.write_entire_file(
				target,
				transmute([]byte)string("keep-me"),
				{.Read_User, .Write_User},
			) ==
			nil,
		)
		link := monitor_join(b.dir, "via-link.json")
		testing.expect(t, os.symlink(target, link) == nil)
		code, out = monitor_run_monitor(&b, "export", link)
		testing.expect_value(t, code, monitor.EXIT_FAILED)
		testing.expect(t, strings.contains(out, "symbolic link"), out)
		testing.expect_value(t, transfer_bytes(target), "keep-me")

		// A regular staging file left from something else is not truncated, and
		// its mode is not how the export is published. The destination stays.
		dest := monitor_join(b.dir, "again.json")
		testing.expect(
			t,
			os.write_entire_file(dest, transmute([]byte)string("keep-dest"), {.Read_User, .Write_User}) ==
			nil,
		)
		stage := fmt.tprintf("%s.leita-new", dest)
		testing.expect(
			t,
			os.write_entire_file(
				stage,
				transmute([]byte)string("keep-stage"),
				{.Read_User, .Write_User, .Read_Group, .Read_Other},
			) ==
			nil,
		)
		stage_before, berr := os.lstat(stage, context.temp_allocator)
		testing.expect(t, berr == nil)
		dest_before, derr := os.lstat(dest, context.temp_allocator)
		testing.expect(t, derr == nil)
		code, out = monitor_run_monitor(&b, "export", dest)
		testing.expect_value(t, code, monitor.EXIT_FAILED)
		testing.expect(t, strings.contains(out, "already there"), out)
		testing.expect_value(t, transfer_bytes(stage), "keep-stage")
		testing.expect_value(t, transfer_bytes(dest), "keep-dest")
		stage_after, aerr := os.lstat(stage, context.temp_allocator)
		testing.expect(t, aerr == nil)
		dest_after, daerr := os.lstat(dest, context.temp_allocator)
		testing.expect(t, daerr == nil)
		testing.expect_value(
			t,
			stage_after.mode & os.Permissions_All,
			stage_before.mode & os.Permissions_All,
		)
		testing.expect_value(
			t,
			dest_after.mode & os.Permissions_All,
			dest_before.mode & os.Permissions_All,
		)
	}

	extra := monitor_join(b.dir, "extra.json")
	// The file repeats the place already watched, identically, and adds another.
	extra_body := strings.concatenate(
		[]string {
			`{"schema":"leita.watches/1","watches":[{"place":"`,
			transfer_place(b.place),
			`","every":"weekly","warn_used":80,"fail_used":95,"min_free":20000000000,"full_within":14,"growth":true},{"place":"`,
			transfer_place(other),
			`","every":"daily","warn_used":0,"fail_used":0,"min_free":0,"full_within":0,"growth":false}]}`,
		},
		context.temp_allocator,
	)
	transfer_write_doc(t, extra, extra_body)
	code, out = monitor_run_monitor(&b, "import", extra)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "imported 1 place"), out)
	testing.expect(t, strings.contains(out, "already watched"), out)
	testing.expect_value(t, len(transfer_watches(t, &b)), 2)
	still, _ := transfer_find(transfer_watches(t, &b), b.place)
	testing.expect_value(t, still.added, added_at)
	testing.expect_value(t, still.every, settings.Frequency.Weekly)
	transfer_expect_unchanged(t, &b)
	testing.expect(t, !os.exists(b.c.paths.history), "import must not write a scan")
}

@(test)
monitor_import_rejects_the_whole_file_and_a_running_schedule :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)

	// A malformed file is refused before the store is asked to merge, and before
	// an evaluation can start. Nothing has been planted yet.
	early := monitor_join(b.dir, "early.json")
	transfer_write_doc(
		t,
		early,
		`{"schema":"leita.watches/1","watches":[{"place":"relative/coursework","every":"daily","warn_used":0,"fail_used":0,"min_free":0,"full_within":0,"growth":false}]}`,
	)
	code, out := monitor_run_monitor(&b, "import", early)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "absolute path"), out)
	testing.expect(t, !os.exists(transfer_stamp(&b)), "a bad file must not start an evaluation")
	transfer_plant(t, &b)
	code, _ = monitor_run_monitor(&b, "add", b.place, "--every", "hourly")
	testing.expect_value(t, code, 0)
	other := monitor_join(b.dir, "projects")
	testing.expect(t, os.make_directory(other) == nil)

	// A valid new place followed by a secret-bearing object. The whole file is
	// refused, so the new place must not appear.
	poison := strings.concatenate(
		[]string {
			`{"schema":"leita.watches/1","watches":[{"place":"`,
			transfer_place(other),
			`","every":"daily","warn_used":0,"fail_used":0,"min_free":0,"full_within":0,"growth":false},{"place":"`,
			transfer_place(b.place),
			`","every":"daily","warn_used":0,"fail_used":0,"min_free":0,"full_within":0,"growth":false,"secret":"hmac-SECRET-value"}]}`,
		},
		context.temp_allocator,
	)
	path := monitor_join(b.dir, "bad.json")
	transfer_write_doc(t, path, poison)
	code, out = monitor_run_monitor(&b, "import", path)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "not copied with the watch list"), out)
	testing.expect(t, strings.contains(out, "nothing was changed"), out)
	testing.expect(t, !strings.contains(out, "hmac-SECRET-value"), out)
	_, found_other := transfer_find(transfer_watches(t, &b), other)
	testing.expect(t, !found_other)

	dup := strings.concatenate(
		[]string {
			`{"schema":"leita.watches/1","watches":[{"place":"`,
			transfer_place(other),
			`","every":"daily","warn_used":0,"fail_used":0,"min_free":0,"full_within":0,"growth":false},{"place":"`,
			transfer_place(other),
			`/","every":"weekly","warn_used":1,"fail_used":0,"min_free":0,"full_within":0,"growth":false}]}`,
		},
		context.temp_allocator,
	)
	transfer_write_doc(t, path, dup)
	code, out = monitor_run_monitor(&b, "import", path)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "listed more than once"), out)
	_, found_other = transfer_find(transfer_watches(t, &b), other)
	testing.expect(t, !found_other)

	conflict := strings.concatenate(
		[]string {
			`{"schema":"leita.watches/1","watches":[{"place":"`,
			transfer_place(b.place),
			`","every":"weekly","warn_used":10,"fail_used":20,"min_free":5,"full_within":3,"growth":true},{"place":"`,
			transfer_place(other),
			`","every":"daily","warn_used":0,"fail_used":0,"min_free":0,"full_within":0,"growth":false}]}`,
		},
		context.temp_allocator,
	)
	testing.expect(t, os.remove(transfer_stamp(&b)) == nil)
	transfer_write_doc(t, path, conflict)
	code, out = monitor_run_monitor(&b, "import", path)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "different schedule or limits"), out)
	testing.expect(t, !os.exists(transfer_stamp(&b)), "a conflict must not start an evaluation")
	testing.expect(
		t,
		os.write_entire_file(
			transfer_stamp(&b),
			transmute([]byte)string("trial-clock-value"),
			{.Read_User, .Write_User},
		) ==
		nil,
	)
	still, _ := transfer_find(transfer_watches(t, &b), b.place)
	testing.expect_value(t, still.every, settings.Frequency.Hourly)
	_, found_other = transfer_find(transfer_watches(t, &b), other)
	testing.expect(t, !found_other)

	huge, _ := strings.repeat("x", TRANSFER_MAX_BYTES + 1, context.temp_allocator)
	transfer_write_doc(t, path, huge)
	code, out = monitor_run_monitor(&b, "import", path)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "too large"), out)

	transfer_write_doc(t, path, `{"schema":"leita.watches/1","watches":[]} SECRET`)
	code, out = monitor_run_monitor(&b, "import", path)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "not a watch list"), out)

	transfer_write_doc(
		t,
		path,
		`{"schema":"leita.watches/1","watches":[{"place":"relative/coursework","every":"daily","warn_used":0,"fail_used":0,"min_free":0,"full_within":0,"growth":false}]}`,
	)
	code, out = monitor_run_monitor(&b, "import", path)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "absolute path"), out)

	transfer_write_doc(
		t,
		path,
		transfer_doc(
			transfer_place(monitor_join(b.dir, "absent")),
			"daily",
			101,
			0,
			0,
			0,
			false,
		),
	)
	code, out = monitor_run_monitor(&b, "import", path)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "warn_used"), out)
	testing.expect_value(t, len(transfer_watches(t, &b)), 1)

	good := monitor_join(b.dir, "good.json")
	transfer_write_doc(t, good, transfer_doc(transfer_place(other), "daily", 0, 0, 0, 0, false))
	testing.expect(t, os.remove(transfer_stamp(&b)) == nil)
	code, _ = monitor_run_monitor(&b, "on")
	testing.expect_value(t, code, 0)
	commands := len(b.commands)
	code, out = monitor_run_monitor(&b, "import", good)
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(out, "leita monitor off"), out)
	testing.expect(t, strings.contains(out, "the watched places were not changed"), out)
	testing.expect_value(t, len(b.commands), commands)
	testing.expect(t, !os.exists(transfer_stamp(&b)), "monitoring on must not start an evaluation")
	_, found_other = transfer_find(transfer_watches(t, &b), other)
	testing.expect(t, !found_other)
	st: settings.Store
	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	testing.expect(t, settings.monitoring(&st))
	settings.close(&st)

	code, _ = monitor_run_monitor(&b, "off")
	testing.expect_value(t, code, 0)
	code, out = monitor_run_monitor(&b, "import", good)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "imported 1 place"), out)
	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	testing.expect(t, !settings.monitoring(&st))
	settings.close(&st)
	_, found_other = transfer_find(transfer_watches(t, &b), other)
	testing.expect(t, found_other)
	still, _ = transfer_find(transfer_watches(t, &b), b.place)
	testing.expect_value(t, still.every, settings.Frequency.Hourly)
	testing.expect(
		t,
		!os.exists(transfer_stamp(&b)),
		"an import that is already unlocked must not stamp",
	)
	testing.expect(
		t,
		os.write_entire_file(
			transfer_stamp(&b),
			transmute([]byte)string("trial-clock-value"),
			{.Read_User, .Write_User},
		) ==
		nil,
	)
	transfer_expect_unchanged(t, &b)

	// A file that would actually add a place, with no stamp and no unlock,
	// starts the evaluation and then inserts. The stamp is this machine's, not
	// a value from the file.
	testing.expect(t, os.remove(transfer_stamp(&b)) == nil)
	b.c.unlocked = false
	fresh := monitor_join(b.dir, "fresh")
	testing.expect(t, os.make_directory(fresh) == nil)
	fresh_doc := monitor_join(b.dir, "fresh.json")
	transfer_write_doc(
		t,
		fresh_doc,
		transfer_doc(transfer_place(fresh), "daily", 0, 0, 0, 0, false),
	)
	commands = len(b.commands)
	code, out = monitor_run_monitor(&b, "import", fresh_doc)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(out, "imported 1 place"), out)
	testing.expect_value(t, len(b.commands), commands)
	testing.expect_value(t, transfer_bytes(transfer_stamp(&b)), "1800000000\n")
	_, found_fresh := transfer_find(transfer_watches(t, &b), fresh)
	testing.expect(t, found_fresh)
	testing.expect_value(t, transfer_bytes(b.c.paths.licence), "leita.signed-line-identity")
	testing.expect_value(
		t,
		transfer_bytes(monitor_join(transfer_dir(b.c.paths.history), "licence-key")),
		"receipt-key-secret",
	)
	testing.expect(t, !os.exists(b.c.paths.history), "import must not write a scan")
}
