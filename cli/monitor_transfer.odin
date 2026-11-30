package leita_cli

import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

import "../history"
import "../monitor"
import "../settings"

/*
leita monitor export / import moves the watch list, and nothing else.

The file is schema leita.watches/1. Each watch is a place and the schedule and
limits add would store. Metrics paths, webhook URLs and secrets, licence lines,
receipt keys, trial clocks, history, baselines, runs and deliveries are not
fields of that schema, and a file that carries them is refused.

Import checks the whole file before it opens the store. It then merges inside
one transaction, and only when the persisted monitoring switch is off. A place
already watched the same way is left as it is. A different schedule or limits
for one place refuses the file. Import does not turn monitoring on.
*/

// TRANSFER_SCHEMA is the only document version export writes and import reads.
TRANSFER_SCHEMA :: "leita.watches/1"

// TRANSFER_MAX_BYTES is the largest watch file import will read.
TRANSFER_MAX_BYTES :: 1 << 20

// TRANSFER_MAX_WATCHES is the most places one file may list.
TRANSFER_MAX_WATCHES :: 256

// TRANSFER_MAX_PLACE_LENGTH is the longest place path, the same bound metrics uses
// for a path it is willing to store.
TRANSFER_MAX_PLACE_LENGTH :: 4096

// TRANSFER_FILE_MODE is owner read and write, where the platform has that
// distinction. A watch file names directories, so it is not left world-readable.
TRANSFER_FILE_MODE :: os.Permissions{.Read_User, .Write_User}

@(private)
TRANSFER_ROOT_KEYS := [2]string{"schema", "watches"}

@(private)
TRANSFER_WATCH_KEYS := [7]string {
	"place",
	"every",
	"warn_used",
	"fail_used",
	"min_free",
	"full_within",
	"growth",
}

// Names that are never watch configuration. Matched without regard to case.
@(private)
TRANSFER_FORBIDDEN := []string {
	"secret",
	"secrets",
	"url",
	"urls",
	"token",
	"tokens",
	"key",
	"keys",
	"licence",
	"license",
	"password",
	"webhook",
	"webhooks",
	"metrics",
	"history",
	"baseline",
	"baselines",
	"receipt",
	"authorization",
	"cookie",
	"cookies",
	"signature",
	"hmac",
}

// monitor_export writes the watched places and their schedule and limits to
// path. It does not change the store.
monitor_export :: proc(c: Monitor_Context, path: string, w: io.Writer) -> int {
	if problem := transfer_check_output(path); problem != "" {
		monitor_errorf(c, w, "%s", problem)
		return monitor.EXIT_FAILED
	}

	st: settings.Store
	if !monitor_open_settings(c, &st, w) {
		return monitor.EXIT_FAILED
	}
	defer settings.close(&st)

	//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
	rows, err := settings.watches(&st, context.temp_allocator)
	if err != nil {
		monitor_errorf(c, w, "cannot read the places: %s", history.describe(err))
		return monitor.EXIT_FAILED
	}

	for row in rows {
		if problem := transfer_check_exportable_place(row.place); problem != "" {
			monitor_errorf(c, w, "%s", problem)
			return monitor.EXIT_FAILED
		}
	}

	body, problem := transfer_render(rows)
	if problem != "" {
		monitor_errorf(c, w, "%s", problem)
		return monitor.EXIT_FAILED
	}
	if problem = transfer_write(path, transmute([]byte)body); problem != "" {
		monitor_errorf(c, w, "%s", problem)
		return monitor.EXIT_FAILED
	}
	fmt.wprintfln(w, "wrote %d %s to %s", len(rows), "place" if len(rows) == 1 else "places", path)
	return 0
}

// monitor_pro_begin is the explicit Pro gate for an action that has already
// been validated. A run that is already unlocked does not stamp. Otherwise
// licence_begin_evaluation may start a missing evaluation and does not restart one that
// is already stored.
@(private)
monitor_pro_begin :: proc(c: Monitor_Context, w: io.Writer) -> bool {
	if c.unlocked {
		return true
	}
	_, unlocked, problem := monitor.licence_begin_evaluation(c.paths.history, "", c.now)
	if unlocked {
		return true
	}
	if problem != "" {
		monitor_errorf(c, w, "%s", problem)
	} else {
		monitor_errorf(c, w, MONITOR_LOCKED)
	}
	return false
}

// monitor_import merges the watch file at path. It does not start monitoring
// or send a request. The file is parsed, then the merge is checked, before
// any evaluation begins. A stored stamp is not rewritten. A licence, receipt
// key, history row or webhook is not read from the file.
//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
monitor_import :: proc(c: Monitor_Context, path: string, w: io.Writer) -> int {
	data, problem := transfer_read(path)
	if problem != "" {
		monitor_errorf(c, w, "%s", problem)
		return monitor.EXIT_FAILED
	}

	rows, parsed := transfer_parse(data)
	if parsed != "" {
		monitor_errorf(c, w, "%s", parsed)
		return monitor.EXIT_FAILED
	}

	st: settings.Store
	if !monitor_open_settings(c, &st, w, write = true) {
		return monitor.EXIT_FAILED
	}
	defer settings.close(&st)

	preview := settings.transfer_preview(&st, rows)
	if preview.status != .Ready {
		return transfer_report_outcome(c, w, preview)
	}
	// An empty file changes nothing, so it does not start an evaluation.
	// A file of places does, once the merge has been accepted, including when
	// every place is already watched the same way.
	if len(rows) > 0 && !monitor_pro_begin(c, w) {
		return monitor.EXIT_FAILED
	}
	report := settings.transfer_apply(&st, rows, time.to_unix_seconds(c.now))
	return transfer_report_outcome(c, w, report)
}

@(private)
transfer_report_outcome :: proc(c: Monitor_Context, w: io.Writer, report: settings.Transfer_Report) -> int {
	switch report.status {
	case .Applied:
		fmt.wprintln(w, transfer_applied_message(report))
		return 0
	case .Ready:
		monitor_errorf(c, w, "cannot import; the watched places were not changed")
		return monitor.EXIT_FAILED
	case .Monitoring_On:
		monitor_errorf(
			c,
			w,
			"monitoring is on; leita monitor off stops it before an import, so a new place is not scanned until monitoring is turned on again; the watched places were not changed",
		)
		return monitor.EXIT_FAILED
	case .Conflict:
		monitor_errorf(
			c,
			w,
			"%s is already watched with a different schedule or limits; the watched places were not changed",
			report.place,
		)
		return monitor.EXIT_FAILED
	case .Duplicate:
		monitor_errorf(
			c,
			w,
			"%s is listed more than once; the watched places were not changed",
			report.place,
		)
		return monitor.EXIT_FAILED
	case .Failed:
		monitor_errorf(
			c,
			w,
			"cannot import: %s; the watched places were not changed",
			history.describe(report.err),
		)
		return monitor.EXIT_FAILED
	}
	monitor_errorf(c, w, "cannot import; the watched places were not changed")
	return monitor.EXIT_FAILED
}

@(private)
//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
transfer_applied_message :: proc(report: settings.Transfer_Report) -> string {
	places := "places"
	if report.added == 1 {
		places = "place"
	}
	if report.added == 0 && report.kept == 0 {
		return "imported nothing; the file lists no places"
	}
	if report.added == 0 {
		//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
		return fmt.tprintf(
			"imported nothing new; %d already watched with the same schedule and limits",
			report.kept,
		)
	}
	if report.kept == 0 {
		//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
		return fmt.tprintf("imported %d %s", report.added, places)
	}
	return fmt.tprintf(
		"imported %d %s; %d already watched with the same schedule and limits",
		report.added,
		places,
		report.kept,
	)
}

// transfer_check_output refuses a destination that is not a new or ordinary file.
// Writing through a symbolic link would replace whatever the link names.
@(private)
transfer_check_output :: proc(path: string) -> string {
	if path == "" || strings.contains_any(path, "\x00\r\n") {
		return "export needs a file path, without line breaks"
	}
	//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
	info, err := os.lstat(path, context.temp_allocator)
	if err != nil {
		return ""
	}
	if info.type == .Symlink {
		return fmt.tprintf("%s is a symbolic link; name the file itself", path)
	}
	if info.type != .Regular {
		return fmt.tprintf("%s is not a file", path)
	}
	return ""
}

// transfer_check_stage is whether stage can be created for this export.
// A symbolic link is refused by name. Any other file that is already there is
// left untouched: export does not truncate it or delete it. Absence is fine.
@(private)
transfer_check_stage :: proc(stage: string) -> string {
	//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
	info, err := os.lstat(stage, context.temp_allocator)
	if err != nil {
		return ""
	}
	if info.type == .Symlink {
		return fmt.tprintf("%s is a symbolic link; name the file itself", stage)
	}
	return fmt.tprintf("%s is already there; the export was not written", stage)
}

// transfer_fill writes data to f, which this export created, and checks that
// the file is owner read and write where the platform records that.
@(private)
transfer_fill :: proc(f: ^os.File, data: []byte) -> string {
	when ODIN_OS != .Windows {
		if err := os.fchmod(f, TRANSFER_FILE_MODE); err != nil {
			return fmt.tprintf("%v", err)
		}
		//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
		info, ferr := os.fstat(f, context.temp_allocator)
		if ferr != nil {
			return fmt.tprintf("%v", ferr)
		}
		if (info.mode & os.Permissions_All) != TRANSFER_FILE_MODE {
			return "the file would not stay private"
		}
	}

	n, werr := os.write(f, data)
	if werr != nil {
		return fmt.tprintf("%v", werr)
	}
	if n != len(data) {
		return "short write"
	}
	return ""
}

@(private)
//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
transfer_write :: proc(path: string, data: []byte) -> string {
	stage := fmt.tprintf("%s.leita-new", path)
	if problem := transfer_check_stage(stage); problem != "" {
		return problem
	}
	// Exclusive create. A file that appeared since the check is not ours.
	f, err := os.open(stage, {.Write, .Create, .Excl}, TRANSFER_FILE_MODE)
	if err != nil {
		return fmt.tprintf("cannot write %s: %v", path, err)
	}
	problem := transfer_fill(f, data)
	os.close(f)
	if problem != "" {
		_ = os.remove(stage)
		return fmt.tprintf("cannot write %s: %s", path, problem)
	}

	if err = os.rename(stage, path); err != nil {
		_ = os.remove(stage)
		return fmt.tprintf("cannot write %s: %v", path, err)
	}
	return ""
}

@(private)
transfer_read :: proc(path: string) -> (data: []byte, problem: string) {
	info, err := os.lstat(path, context.temp_allocator)
	if err != nil {
		return nil, fmt.tprintf("cannot read %s: %v", path, err)
	}
	if info.type == .Symlink {
		info, err = os.stat(path, context.temp_allocator)
		if err != nil {
			return nil, fmt.tprintf("cannot read %s: %v", path, err)
		}
	}
	if info.type != .Regular {
		return nil, fmt.tprintf("%s is not a file", path)
	}
	if info.size < 0 || info.size > TRANSFER_MAX_BYTES {
		return nil, "that watch list is too large; nothing was changed"
	}
	//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
	data, err = os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return nil, fmt.tprintf("cannot read %s: %v", path, err)
	}
	if len(data) > TRANSFER_MAX_BYTES {
		return nil, "that watch list is too large; nothing was changed"
	}
	return data, ""
}

@(private)
transfer_parse :: proc(data: []byte) -> (rows: []settings.Watch, problem: string) {
	text := string(data)
	end, one := transfer_find_object_end(text)
	if !one {
		return nil, "that file is not a watch list; nothing was changed"
	}
	for i in end ..< len(text) {
		switch text[i] {
		case ' ', '\t', '\n', '\r':
		case:
			return nil, "that file is not a watch list; nothing was changed"
		}
	}

	value, jerr := json.parse(
		data[:end],
		.JSON,
		parse_integers = true,
		allocator = context.temp_allocator,
	)
	if jerr != .None {
		return nil, "that file is not a watch list; nothing was changed"
	}
	root, is_object := value.(json.Object)
	if !is_object {
		return nil, "that file is not a watch list; nothing was changed"
	}
	if problem = transfer_check_keys(root, TRANSFER_ROOT_KEYS[:], "the file"); problem != "" {
		return nil, problem
	}
	schema, is_schema := root["schema"].(json.String)
	if !is_schema || schema != TRANSFER_SCHEMA {
		return nil, "the schema must be leita.watches/1; nothing was changed"
	}
	list, is_list := root["watches"].(json.Array)
	if !is_list {
		return nil, "that file is not a watch list; nothing was changed"
	}
	if len(list) > TRANSFER_MAX_WATCHES {
		return nil, "that watch list is too large; nothing was changed"
	}

	//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
	found := make([dynamic]settings.Watch, context.temp_allocator)
	for item in list {
		obj, is_obj := item.(json.Object)
		if !is_obj {
			return nil, "that file is not a watch list; nothing was changed"
		}
		if problem = transfer_check_keys(obj, TRANSFER_WATCH_KEYS[:], "a watch"); problem != "" {
			return nil, problem
		}
		row, row_problem := transfer_watch(obj)
		if row_problem != "" {
			return nil, row_problem
		}
		for earlier in found {
			if earlier.place == row.place {
				//review:ignore odin-temp-in-loop the loop returns on its first message, or is bounded by the small watch list
				return nil, fmt.tprintf(
					"%s is listed more than once; nothing was changed",
					row.place,
				)
			}
		}
		append(&found, row)
	}
	return found[:], ""
}

@(private)
//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
transfer_watch :: proc(obj: json.Object) -> (row: settings.Watch, problem: string) {
	place, place_ok := obj["place"].(json.String)
	if !place_ok {
		return {}, "a watch needs place; nothing was changed"
	}
	every_name, every_ok := obj["every"].(json.String)
	if !every_ok || !transfer_is_every_name(every_name) {
		return {}, transfer_every_problem(every_name)
	}
	every, known := settings.frequency_named(every_name)
	if !known {
		return {}, transfer_every_problem(every_name)
	}
	warn, warn_ok := transfer_int(obj, "warn_used")
	if !warn_ok || warn < 0 || warn > 100 {
		return {}, transfer_check_bound("warn_used", "a percent from 0 to 100", warn, warn_ok)
	}
	fail, fail_ok := transfer_int(obj, "fail_used")
	if !fail_ok || fail < 0 || fail > 100 {
		return {}, transfer_check_bound("fail_used", "a percent from 0 to 100", fail, fail_ok)
	}
	free, free_ok := transfer_int(obj, "min_free")
	if !free_ok || free < 0 {
		return {}, transfer_check_bound("min_free", "bytes, not a negative number", free, free_ok)
	}
	within, within_ok := transfer_int(obj, "full_within")
	if !within_ok || within < 0 {
		return {}, transfer_check_bound("full_within", "days, not a negative number", within, within_ok)
	}
	growth, growth_ok := obj["growth"].(json.Boolean)
	if !growth_ok {
		return {}, "a watch needs growth; nothing was changed"
	}

	if problem = transfer_place_text(place); problem != "" {
		return {}, problem
	}
	if !filepath.is_abs(place) {
		//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
		return {}, fmt.tprintf("%s must be an absolute path; nothing was changed", place)
	}
	canon := monitor.place_of(place)
	if canon != place && !filepath.is_abs(canon) {
		//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
		return {}, fmt.tprintf("%s must be an absolute path; nothing was changed", place)
	}
	if !os.exists(canon) {
		return {}, fmt.tprintf("%s is not there; nothing was changed", canon)
	}
	row = settings.Watch {
		place = canon,
		every = every,
		limits = {
			warn_used = int(warn),
			fail_used = int(fail),
			min_free = u64(free),
			full_within = int(within),
			growth = growth,
		},
	}
	return row, ""
}

@(private)
transfer_int :: proc(obj: json.Object, key: string) -> (n: i64, ok: bool) {
	n, ok = obj[key].(json.Integer)
	return
}

@(private)
//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
transfer_check_bound :: proc(name, what: string, n: i64, ok: bool) -> string {
	if !ok {
		return fmt.tprintf("a watch needs %s; nothing was changed", name)
	}
	return fmt.tprintf("%s is %s, not %d; nothing was changed", name, what, n)
}

@(private)
transfer_is_every_name :: proc(name: string) -> bool {
	return name == "hourly" || name == "daily" || name == "weekly"
}

@(private)
//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
transfer_every_problem :: proc(name: string) -> string {
	if len(name) > 16 {
		return "every is hourly, daily or weekly; nothing was changed"
	}
	for r in name {
		if r < 'a' || r > 'z' {
			return "every is hourly, daily or weekly; nothing was changed"
		}
	}
	if name == "" {
		return "every is hourly, daily or weekly; nothing was changed"
	}
	//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
	return fmt.tprintf("every is hourly, daily or weekly, not %q; nothing was changed", name)
}

@(private)
transfer_place_text :: proc(place: string) -> string {
	if place == "" {
		return "a watch needs place; nothing was changed"
	}
	if len(place) > TRANSFER_MAX_PLACE_LENGTH {
		return "a place is too long; nothing was changed"
	}
	for r in place {
		if r < 0x20 || r == 0x7f {
			return "a place contains a control character; nothing was changed"
		}
	}
	return ""
}

@(private)
//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
transfer_check_exportable_place :: proc(place: string) -> string {
	if problem := transfer_place_text(place); problem != "" {
		return fmt.tprintf("cannot export %s", place)
	}
	if !filepath.is_abs(place) {
		return fmt.tprintf("cannot export %s: it is not an absolute path", place)
	}
	return ""
}

@(private)
transfer_check_keys :: proc(obj: json.Object, allowed: []string, what: string) -> string {
	for key in obj {
		if !transfer_allowed(key, allowed) {
			return transfer_unknown_problem(key)
		}
	}

	for key in allowed {
		if _, ok := obj[key]; !ok {
			//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
			//review:ignore odin-temp-in-loop the loop returns on its first message, or is bounded by the small watch list
			return fmt.tprintf("%s needs %s; nothing was changed", what, key)
		}
	}
	return ""
}

@(private)
transfer_allowed :: proc(key: string, allowed: []string) -> bool {
	for name in allowed {
		if key == name {
			return true
		}
	}
	return false
}

@(private)
transfer_unknown_problem :: proc(key: string) -> string {
	for name in TRANSFER_FORBIDDEN {
		if strings.equal_fold(key, name) {
			//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
			//review:ignore odin-temp-in-loop the loop returns on its first message, or is bounded by the small watch list
			return fmt.tprintf("%s is not copied with the watch list; nothing was changed", key)
		}
	}

	if len(key) > 64 {
		return "the file has a field this watch list does not use; nothing was changed"
	}
	for r in key {
		if r < 0x20 || r == 0x7f || r == '"' {
			return "the file has a field this watch list does not use; nothing was changed"
		}
	}
	//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
	return fmt.tprintf("%s is not watch configuration; nothing was changed", key)
}

// transfer_find_object_end reports the byte after the single top-level object.
// Nested values deeper than the watch list are refused, as is a second value.
@(private)
transfer_find_object_end :: proc(data: string) -> (end: int, ok: bool) {
	i := 0
	for i < len(data) && transfer_is_space(data[i]) {
		i += 1
	}
	if i >= len(data) || data[i] != '{' {
		return 0, false
	}

	depth := 0
	in_string := false
	escape := false
	for ; i < len(data); i += 1 {
		c := data[i]
		if in_string {
			if escape {
				escape = false
				continue
			}
			if c == '\\' {
				escape = true
				continue
			}
			if c == '"' {
				in_string = false
			}
			continue
		}
		switch c {
		case '"':
			in_string = true
		case '{', '[':
			depth += 1
			if depth > 8 {
				return 0, false
			}
		case '}', ']':
			depth -= 1
			if depth == 0 {
				return i + 1, true
			}
			if depth < 0 {
				return 0, false
			}
		}
	}
	return 0, false
}

@(private)
transfer_is_space :: proc(c: byte) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

@(private)
transfer_render :: proc(rows: []settings.Watch) -> (body: string, problem: string) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "{\n  \"schema\": \"")
	strings.write_string(&b, TRANSFER_SCHEMA)
	strings.write_string(&b, "\",\n  \"watches\": [")
	for row, i in rows {
		//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
		//review:ignore odin-avoidable-allocation bounded by the small watch list; the copy keeps the quoting in one place
		//review:ignore odin-temp-in-loop the loop returns on its first message, or is bounded by the small watch list
		quoted, err := json.marshal(row.place, allocator = context.temp_allocator)
		if err != nil {
			return "", "cannot write the watch list"
		}
		if i == 0 {
			strings.write_string(&b, "\n")
		} else {
			strings.write_string(&b, ",\n")
		}
		// fmt treats a single brace as a verb. Doubled braces are the JSON braces.
		_ = fmt.sbprintf(
			&b,
			"    {{\n      \"place\": %s,\n      \"every\": \"%s\",\n      \"warn_used\": %d,\n      \"fail_used\": %d,\n      \"min_free\": %d,\n      \"full_within\": %d,\n      \"growth\": %s\n    }}",
			string(quoted),
			settings.FREQUENCY_NAMES[row.every],
			row.limits.warn_used,
			row.limits.fail_used,
			row.limits.min_free,
			row.limits.full_within,
			"true" if row.limits.growth else "false",
		)
	}
	if len(rows) == 0 {
		strings.write_string(&b, "]\n}\n")
	} else {
		strings.write_string(&b, "\n  ]\n}\n")
	}
	return strings.to_string(b), ""
}
