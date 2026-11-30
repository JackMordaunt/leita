//review:ignore history-coupled-file a new tool: nothing else in its folder changes with it
// Drive the real Leita window, headless, one command per line on stdin, so an
// agent can use it as a person would. See README.md.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"
import "jm:i18n"
import "jm:ui"
import "jm:ui/ops"
import "jm:ui/render"

import "../../gui/app"
import "../../gui/command"
import "../../gui/msg"
import "../../gui/view"
import "../../journal"
import "../../licence"
import "../../schedule"

Options :: struct {
	out:         string,
	trial_days:  int,
	trial_ended: bool,
	licensed:    bool,
	locale:      i18n.Locale,
	locale_tag:  string,
	dark:        bool,
	size:        ops.Size,
	unit:        int, // bytes in a story gigabyte: 1 MB by default
	update:      string, // current | newer | offline
	offline:     bool,
	no_scan:     bool,
	linger:      bool, // loginctl says Linger=yes
	recorder:    string, // none | installed-stopped | running
}

Session :: struct {
	o:       Options,
	f:       Fixture,
	stub:    Stub,
	sched:   schedule.Host,
	host:    app.Host,
	model:   view.Model,
	h:       render.Headless,
	step:    int,
	prev:    map[string]bool, // the last outline's lines without bounds
	url:     string, // the last URL the view asked to open
	blocked: string, // the last command the guard dropped, until a look says so
	live:    bool, // the session's own host is running
	notes:   [dynamic]Note, // every notice and toast seen, by when
	tick:    int, // frames run, for sampling
	since:   f64, // simulated time the current command began
	disk:    struct {
		seen:        u32, // the desk's scan generation the numbers belong to
		total, free: u64,
	},
}

// ---- options -------------------------------------------------------------

print_usage :: proc() {
	fmt.eprintln(`usage: usability --out DIR [--trial-days N | --trial-ended | --licensed]
                 [--locale de] [--theme light|dark] [--size 1280x800]
                 [--update current|newer|offline] [--offline] [--no-scan] [--unit-kb 1000]
                 [--linger yes|no] [--recorder none|installed-stopped|running]
Reads one command per line on stdin; see tools/usability/README.md.`)
	os.exit(2)
}

parse :: proc(temp := context.temp_allocator) -> (o: Options) {
	o = {trial_days = 14, size = {1280, 800}, unit = 1_000_000, update = "current", linger = true, recorder = "none", locale = .English, locale_tag = "en"}
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		value :: proc(args: []string, i: ^int) -> string {
			if i^ + 1 >= len(args) {print_usage()}
			i^ += 1
			return args[i^]
		}
		switch arg {
		case "--out": o.out = value(args, &i)
		case "--trial-days":
			n, ok := strconv.parse_int(value(args, &i))
			if !ok || n < 1 || n > 30 {fmt.eprintln("--trial-days is 1 to 30"); print_usage()}
			o.trial_days = n
		case "--trial-ended": o.trial_ended = true
		case "--licensed": o.licensed = true
		case "--theme":
			t := value(args, &i)
			if t != "light" && t != "dark" {print_usage()}
			o.dark = t == "dark"
		case "--size":
			w, _, h := strings.partition(value(args, &i), "x")
			wf, wok := strconv.parse_f32(w)
			hf, hok := strconv.parse_f32(h)
			if !wok || !hok || wf < 480 || hf < 360 {fmt.eprintln("--size is WxH, at least 480x360"); print_usage()}
			o.size = {wf, hf}
		case "--locale":
			tag := value(args, &i)
			found := false
			for l in msg.OFFERED {
				t := i18n.locale_tag(l)
				if t == tag || strings.has_prefix(t, strings.concatenate({tag, "-"}, temp)) {
					o.locale, o.locale_tag, found = l, t, true
					break
				}
			}
			if !found {fmt.eprintfln("--locale %s is not one the window offers", tag); print_usage()}
		case "--update":
			o.update = value(args, &i)
			if o.update != "current" && o.update != "newer" && o.update != "offline" {print_usage()}
		case "--offline": o.offline = true
		case "--linger":
			l := value(args, &i)
			if l != "yes" && l != "no" {print_usage()}
			o.linger = l == "yes"
		case "--recorder":
			o.recorder = value(args, &i)
			if o.recorder != "none" && o.recorder != "installed-stopped" && o.recorder != "running" {print_usage()}
		case "--no-scan": o.no_scan = true
		case "--unit-kb":
			n, ok := strconv.parse_int(value(args, &i))
			if !ok || n < 1 {print_usage()}
			o.unit = n * 1000
		case: print_usage()
		}
	}
	if o.out == "" {print_usage()}
	if int(o.trial_ended) + int(o.licensed) > 1 {fmt.eprintln("--trial-ended and --licensed exclude each other"); print_usage()}
	return
}

// ---- the world -----------------------------------------------------------

// isolate points every place the app looks for a person's files at the fixture,
// and every program it might start at a stand-in.
isolate :: proc(s: ^Session, temp := context.temp_allocator) {
	f := &s.f
	for name in ([]string{"LEITA_SYNTHETIC", "LEITA_LICENCE", "LEITA_ACTIVATE_URL", "LEITA_RELEASE_BASE", "LEITA_UPDATE_SEED", "APPIMAGE", "SUDO_USER", "LEITA_DESK_TRACE"}) {
		os.unset_env(name)
	}
	os.set_env("HOME", f.home)
	os.set_env("XDG_DATA_HOME", join(f.home, ".local/share"))
	os.set_env("XDG_CONFIG_HOME", join(f.home, ".config"))
	os.set_env("XDG_CACHE_HOME", join(f.home, ".cache"))
	os.set_env("XDG_STATE_HOME", join(f.home, ".local/state"))
	os.set_env("LEITA_COLOR", "never")
	os.set_env("LEITA_BUY_URL", fmt.aprintf("http://127.0.0.1:%d/buy", s.stub.port, allocator = temp))
	os.set_env("PATH", fmt.aprintf("%s:%s", f.bin, os.get_env("PATH", temp), allocator = temp))
}

// write_licence_state writes the files the chosen licence state reads at start.
write_licence_state :: proc(s: ^Session) {
	day := 24 * time.Hour
	stamp := time.now()
	switch {
	case s.o.licensed:
		write(join(s.f.state, "licence"), fmt.tprintf("%s\n", s.stub.line))
		os.chmod(join(s.f.state, "licence"), {.Read_User, .Write_User})
	case s.o.trial_ended:
		stamp = time.time_add(stamp, -40 * day)
	case:
		gone := time.Duration(30 - s.o.trial_days) * day
		if gone > 0 {gone += time.Hour}
		stamp = time.time_add(stamp, -gone)
	}
	write(join(s.f.state, licence.FIRST_USE), fmt.tprintf("%d\n", time.to_unix_seconds(stamp)))
}

// fake_run is the scheduler: it records what the app would have installed and
// never runs a command.
Fake :: struct {
	log:    string,
	active: bool,
	linger: bool,
}

//review:ignore odin-allocator-parameter schedule.Runner fixes this procedure's signature, so it cannot take an allocator
fake_run :: proc(argv: []string, user: rawptr) -> schedule.Outcome {
	f := (^Fake)(user)
	line := strings.join(argv, " ", context.temp_allocator)
	if strings.has_prefix(line, "loginctl show-user") {
		return {ok = true, out = "Linger=yes" if f.linger else "Linger=no"}
	}
	if h, err := os.open(f.log, {.Write, .Create, .Append}, os.Permissions_Read_Write_All); err == nil {
		fmt.fprintfln(h, "scheduler: %s", line)
		os.close(h)
	}
	switch {
	case strings.contains(line, "enable --now"): f.active = true
	case strings.contains(line, "disable --now"):
		if !f.active {return {err = "Failed to disable unit: Unit leita-monitor.timer does not exist"}}
		f.active = false
	case strings.contains(line, "is-active"):
		if !f.active {return {out = "inactive", err = "inactive"}}
		return {ok = true, out = "active"}
	}
	return {ok = true}
}

fake: Fake

// fix_disk makes the disk the story's: 256 units with 14 free at the start,
// whatever the machine's. The app measures the real filesystem when a scan
// begins, so this overwrites that, and tells the host to answer again when it
// changed something. A scan that follows a clean up sees the space it freed;
// without a rescan, free space stays what it was, as in the app.
fix_disk :: proc(s: ^Session) {
	scan := s.host.desk.scan
	if scan == nil || !scan.resolved {return}
	if s.disk.seen != s.host.desk.generation {
		s.disk.seen = s.host.desk.generation
		unit := u64(s.o.unit)
		used := tree_bytes(s.f.home) + OTHER_UNITS * unit
		s.disk.total = DISK_UNITS * unit
		s.disk.free = s.disk.total - min(used, s.disk.total)
	}
	if scan.disk_total != s.disk.total || scan.disk_free != s.disk.free {
		scan.disk_total, scan.disk_free = s.disk.total, s.disk.free
		app.send(&s.host, command.Command(command.Language{locale = u8(s.model.locale)}))
	}
}

host_init :: proc(s: ^Session, path: string, h: ^app.Host) {
	s.sched = {
		run    = fake_run,
		user   = &fake,
		system = .Systemd,
		uid    = "1000",
		login  = "alex",
		units  = join(s.f.home, ".config/systemd/user"),
		agents = join(s.f.home, "Library/LaunchAgents"),
		log    = join(s.f.home, "Library/Logs/leita/monitor.log"),
		temp   = s.f.root,
	}
	fake.log = join(s.o.out, "external.log")
	fake.linger = s.o.linger
	port := s.stub.port
	activate := fmt.aprintf("http://127.0.0.1:%d/activate", port if !s.o.offline else 1)
	release := fmt.aprintf("http://127.0.0.1:%d/release", port if !(s.o.offline || s.o.update == "offline") else 1)
	app.init(
		h,
		path,
		kept = join(s.f.state, "history.db"),
		// reports left to the app: its save dialog starts at Documents, under HOME.
		thumbs = s.f.state,
		licence_key = s.stub.licence_pub[:], // the host keeps this slice
		activate_url = activate,
		release_base = release,
		update_key = s.stub.update_pub[:],
		update_exe = join(s.f.bin, ASSET),
		scheduler = &s.sched,
		monitor_argv = {join(s.f.bin, "leita")},
	)
	// Never ask the system for a password: the stand-in refuses.
	h.desk.monitoring.elevate = join(s.f.bin, "pkexec")
}

// scan_baseline scans the day-0 tree in a host of its own, so the history holds a
// snapshot to compare the session's scan with.
scan_baseline :: proc(s: ^Session, allocator := context.allocator) -> bool {
	h := new(app.Host, allocator)
	defer free(h, allocator)

	host_init(s, s.f.home, h)
	defer app.stop(h)

	deadline := time.tick_now()._nsec + i64(60 * time.Second)
	for time.tick_now()._nsec < deadline {
		if h.desk.snapshot != 0 && h.desk.scan != nil && h.desk.scan.state == .Done {return true}
		time.sleep(10 * time.Millisecond)
	}
	fmt.eprintln("usability: the baseline scan did not finish")
	return false
}

// ---- safety --------------------------------------------------------------

guarded_session: ^Session

// guard_command is the host's command intake with one check in front: a command that
// would read or write a path outside the fixture (a scan of a folder typed into
// the location bar, say) is dropped, and the next observation says so. Entries
// of the scan are the fixture's own, so the rest go through.
guard_command :: proc(user: rawptr, c: ui.Command) {
	s := guarded_session
	//review:ignore odin-allocator-contract the blocked note outlives the command, so it is deliberately heap-made for the session
	refuse :: proc(s: ^Session, what, path: string) {
		s.blocked = fmt.aprintf("BLOCKED: %s %q is outside the fixture (%s); the usability driver only touches the fixture", what, path, s.f.root)
	}
	if v, ok := ui.command_as(c, command.Command); ok {
		switch &x in v {
		case command.Scan:
			if p := command.text_of(&x.path); !inside(&s.f, p) {refuse(s, "scan of", p); return}
		case command.Watch:
			if p := command.text_of(&x.path); !inside(&s.f, p) {refuse(s, "watching", p); return}
		case command.Export:
			if p := command.text_of(&x.path); p != "" && !inside(&s.f, p) {refuse(s, "export to", p); return}
		case command.Add_Licence:
			if p := command.text_of(&x.text); x.file && !inside(&s.f, p) {refuse(s, "reading", p); return}
		case command.Stop, command.Locate, command.Open, command.Trash, command.Rename, command.Clean,
		     command.Empty_Trash, command.Baseline, command.Reveal, command.Show_Trash, command.Reopen_History, command.Locate_Database,
		     command.Language, command.Theme, command.Title_Bar, command.Monitoring, command.Unwatch, command.Recording,
		     command.Check_Update, command.Apply_Update, command.Automatic_Checks, command.Dismiss_Update, command.Dismiss_Trial, command.Begin_Trial, command.Dismiss_Recommend,
		     command.Add_Webhook, command.Remove_Webhook, command.Test_Webhook:
		}
	}
	app.on_command(user, c)
}

// ---- frames --------------------------------------------------------------

frame :: proc(s: ^Session, dt: f32 = 1.0 / 60, temp := context.temp_allocator) {
	if s.live {fix_disk(s)}
	ui.probe_advance(&s.h.p, 1, dt)
	s.tick += 1
	// Notices and toasts come and go inside one command's settling; look every
	// third frame (50 ms) so none is missed.
	if s.live && s.tick % 3 == 0 {
		t := tree_build(&s.h.p)
		note_sample(s, &t)
	}
	free_all(temp)
}

busy :: proc(s: ^Session) -> bool {
	w := &s.host.walking
	sync.guard(&w.mutex)
	return w.scan != nil
}

digest :: proc(s: ^Session) -> u64 {
	f := ui.probe_current(&s.h.p)
	h := u64(14695981039346656037)
	mix :: proc(h: ^u64, v: u64) {
		h^ = (h^ ~ v) * 1099511628211
	}
	mix(&h, u64(len(f.draws)))
	for n in f.nodes {
		mix(&h, u64(n.id))
		mix(&h, u64(transmute(u16)n.semantics.states))
		mix(&h, u64(n.rect.x * 4))
		mix(&h, u64(n.rect.y * 4))
		mix(&h, u64(len(n.semantics.label)))
		mix(&h, u64(len(n.semantics.value)))
	}
	return h
}

FRAME_CAP :: 600

// settle runs frames until nothing is pending: no scan walking, no animation
// asking for a frame, and the picture unchanged for a few frames in a row.
// A text caret that blinks forever is let go after 45 quiet frames.
settle :: proc(s: ^Session, quiet := 150 * time.Millisecond, at_least := 12) -> (frames: int, settled: bool) {
	last, stable := digest(s), 0
	changed := time.tick_now()
	for frames < FRAME_CAP {
		frame(s)
		time.sleep(1 * time.Millisecond) // the host's threads answer in real time
		frames += 1
		d := digest(s)
		if d != last {last, stable, changed = d, 0, time.tick_now()} else {stable += 1}
		if frames < at_least || busy(s) {continue}
		// Work on the host's threads (a report being written) shows up as a
		// change some milliseconds on, so the picture has to hold still for a
		// moment of real time as well as for a few frames.
		still := time.tick_since(changed) >= quiet
		if (!s.h.p.wants_frame && stable >= 4 && still) || (stable >= 45 && still) {return frames, true}
	}
	return frames, false
}

now :: proc(s: ^Session) -> f64 {
	return s.h.p.time
}

// ---- commands ------------------------------------------------------------

// words splits a line into tokens: bare words and "quoted text" with \" and \\.
words :: proc(line: string, allocator := context.allocator) -> (out: [dynamic]string, ok: bool) {
	out = make([dynamic]string, allocator)
	b := strings.builder_make(allocator)
	i := 0
	for i < len(line) {
		c := line[i]
		if c == ' ' || c == '\t' {i += 1; continue}
		strings.builder_reset(&b)
		if c == '"' {
			i += 1
			closed := false
			for i < len(line) {
				if line[i] == '\\' && i + 1 < len(line) {
					switch line[i + 1] {
					case 'n': strings.write_byte(&b, '\n')
					case: strings.write_byte(&b, line[i + 1])
					}
					i += 2
				} else if line[i] == '"' {
					closed = true
					i += 1
					break
				} else {
					strings.write_byte(&b, line[i])
					i += 1
				}
			}
			if !closed {return out, false}
		} else {
			for i < len(line) && line[i] != ' ' && line[i] != '\t' {
				strings.write_byte(&b, line[i])
				i += 1
			}
		}
		append(&out, strings.clone(strings.to_string(b), allocator))
	}
	return out, true
}

Result :: struct {
	ok:      bool,
	matched: string,
	err:     string,
}

// Strings that outlive a command's frames are made on the heap: a frame frees
// the temporary allocator.
fail :: proc(format: string, args: ..any) -> Result {
	return {err = fmt.aprintf(format, ..args)}
}

// target finds what a name and an optional #index mean on the current frame.
target :: proc(s: ^Session, args: []string, verb: string, temp := context.temp_allocator) -> (pos: ops.Point, matched: string, err: string) {
	if len(args) == 0 {return {}, "", fmt.aprintf("%s needs a name", verb)}
	rest := args
	index := 0
	if last := rest[len(rest) - 1]; len(last) > 1 && last[0] == '#' {
		n, ok := strconv.parse_int(last[1:])
		if !ok || n < 1 {return {}, "", fmt.aprintf("%q is not an index like #2", last)}
		index, rest = n, rest[:len(rest) - 1]
	}
	name := strings.join(rest, " ", temp)
	t := tree_build(&s.h.p)
	found := matches(&t, name)
	if len(found) == 0 {
		if hit, ok := ui.probe_find_top(&s.h.p, name); ok {
			r := ops.transform_rect(hit.transform, ops.shape_bounds(&s.h.p.scene, hit.shape))
			c := ops.Point{r.x + r.w / 2, r.y + r.h / 2}
			if over, hit_ok := ui.hit_test(t.f, c, .Press); !hit_ok || over.area != hit.area {
				return {}, "", fmt.aprintf("%q is on screen but covered or out of view, so a click would not reach it", name)
			}
			return c, fmt.aprintf("tag %q", name), ""
		}
		list := nearest(&t, name)
		if len(list) == 0 {return {}, "", fmt.aprintf("nothing named %q is on screen", name)}
		quoted := make([dynamic]string, temp)
		for l in list {append(&quoted, fmt.aprintf("%q", l, allocator = temp))}
		return {}, "", fmt.aprintf("nothing named %q; closest names: %s", name, strings.join(quoted[:], ", ", temp))
	}
	pick := 0
	if index > 0 {
		if index > len(found) {return {}, "", fmt.aprintf("%q has %d match(es), not %d", name, len(found), index)}
		pick = index - 1
	} else if len(found) > 1 {
		b := strings.builder_make(temp)
		for m, k in found[:min(len(found), 6)] {
			n := t.f.nodes[m]
			fmt.sbprintf(&b, "\n    #%d %s %q %s", k + 1, ui.role_name(n.semantics.role), short(label_of(&t, m), 50), bounds(n.rect))
		}
		return {}, "", fmt.aprintf("%d things are named %q; repeat the command with an index, e.g. #1:%s", len(found), name, strings.to_string(b))
	}
	i := found[pick]
	n := t.f.nodes[i]
	c := ops.Point{n.rect.x + n.rect.w / 2, n.rect.y + n.rect.h / 2}
	hit, over := ui.hit_test(t.f, c, .Press)
	if !over {
		return {}, "", fmt.aprintf("%s %q is not reachable: it is clipped or scrolled out of view (try scroll)", ui.role_name(n.semantics.role), short(label_of(&t, i), 50))
	}
	if hit.layer < n.layer {
		return {}, "", fmt.aprintf("%s %q is covered by something on top of it", ui.role_name(n.semantics.role), short(label_of(&t, i), 50))
	}
	return c, fmt.aprintf("%s %q %s", ui.role_name(n.semantics.role), short(label_of(&t, i), 50), bounds(n.rect)), ""
}

point :: proc(args: []string, verb: string) -> (p: ops.Point, ok: bool) {
	if len(args) != 2 {return {}, false}
	x, xok := strconv.parse_f32(args[0])
	y, yok := strconv.parse_f32(args[1])
	return {x, y}, xok && yok
}

chord :: proc(text: string, temp := context.temp_allocator) -> (key: ui.Key, mods: ui.Mods, ok: bool) {
	parts := strings.split(text, "+", temp)
	for part, k in parts {
		name := strings.to_lower(part, temp)
		if k < len(parts) - 1 {
			switch name {
			case "ctrl", "control": mods += {.Ctrl}
			case "shift": mods += {.Shift}
			case "alt", "option": mods += {.Alt}
			case "super", "cmd", "meta", "win": mods += {.Super}
			case "shortcut": mods += {ui.SHORTCUT}
			case "word": mods += {ui.WORD_MOD}
			case: return
			}
			continue
		}
		alias := name
		switch name {
		case "esc": alias = "escape"
		case "return": alias = "enter"
		case "pgup", "pageup": alias = "page_up"
		case "pgdn", "pagedown": alias = "page_down"
		case "del": alias = "delete"
		case "backspace": alias = "backspace"
		case "space", " ": alias = "space"
		}
		if len(alias) == 1 && alias[0] >= '0' && alias[0] <= '9' {alias = fmt.aprintf("n%s", alias, allocator = temp)}
		for k in ui.Key {
			if strings.to_lower(fmt.aprint(k, allocator = temp), temp) == alias {
				return k, mods, true
			}
		}
		return
	}
	return
}

drag :: proc(s: ^Session, from: ops.Point, dx, dy: f32) {
	p := &s.h.p
	ui.router_push(&p.router, {kind = .Move, pos = from})
	ui.router_push(&p.router, {kind = .Press, pos = from, button = .Left})
	frame(s)
	at := from
	for i in 1 ..= 4 {
		at = {from.x + dx * f32(i) / 4, from.y + dy * f32(i) / 4}
		ui.router_push(&p.router, {kind = .Move, pos = at})
		frame(s)
	}
	ui.router_push(&p.router, {kind = .Release, pos = at, button = .Left})
	frame(s)
}

pick :: proc(s: ^Session, args: []string, temp := context.temp_allocator) -> Result {
	q, open := ui.probe_picking(&s.h.p)
	if !open {return fail("no file dialog is open")}
	path := ""
	if len(args) > 0 {
		path = args[0]
		if !strings.has_prefix(path, "/") {path = join(s.f.exports, path)}
		path, _ = filepath.clean(path, temp)
	} else if q.kind == .Save {
		path = join(q.start if q.start != "" else s.f.exports, q.name)
	} else {
		path = q.start
	}
	if !inside(&s.f, path) {
		return fail("refused: %s is outside the fixture (%s)", path, s.f.root)
	}
	ui.probe_pick(&s.h.p, path)
	return {ok = true, matched = fmt.aprintf("picked %s", path)}
}

//review:ignore odin-allocator-contract its Result strings outlive the frame by design and fail, being variadic, cannot take an allocator
run :: proc(s: ^Session, line: string) -> (r: Result, verb: string, end: bool) {
	args, ok := words(line)
	if !ok {return fail("unbalanced quote"), "", false}
	if len(args) == 0 {return {ok = true}, "", false}
	verb = args[0]
	rest := args[1:]
	p := &s.h.p
	switch verb {
	case "look":
		r.ok = true
	case "click", "double-click", "right-click":
		pos, matched, err := target(s, rest, verb)
		if err != "" {return fail("%s", err), verb, false}
		button := ui.Button.Right if verb == "right-click" else ui.Button.Left
		ui.probe_click_at(p, pos, button)
		if verb == "double-click" {ui.probe_click_at(p, pos, button, 2)}
		r = {ok = true, matched = matched}
	case "click-at":
		pos, good := point(rest, verb)
		if !good {return fail("click-at X Y"), verb, false}
		ui.probe_click_at(p, pos)
		r = {ok = true, matched = fmt.aprintf("point %.0f,%.0f", pos.x, pos.y)}
	case "hover", "hover-at":
		matched := ""
		pos: ops.Point
		if verb == "hover" {
			err: string
			pos, matched, err = target(s, rest, verb)
			if err != "" {return fail("%s", err), verb, false}
		} else {
			good: bool
			pos, good = point(rest, verb)
			if !good {return fail("hover-at X Y"), verb, false}
			matched = fmt.aprintf("point %.0f,%.0f", pos.x, pos.y)
		}
		ui.probe_move(p, pos.x, pos.y)
		// Tooltips and hover states arrive after a pause, as for a person.
		for _ in 0 ..< 45 {frame(s)}
		r = {ok = true, matched = matched}
	case "type":
		if len(rest) != 1 {return fail("type \"text\""), verb, false}
		if _, focused := text_focus(s); !focused {
			r.err = "note: no text field is focused, so the text may go nowhere; click a field first"
		}
		ui.probe_type(p, rest[0])
		r.ok = true
	case "key":
		if len(rest) != 1 {return fail("key CHORD, e.g. key Tab, key Ctrl+F"), verb, false}
		k, mods, good := chord(rest[0])
		if !good {return fail("%q is not a key; try Enter, Escape, Tab, Left, Page_Down, F5, A, 1, or Ctrl+F", rest[0]), verb, false}
		ui.probe_key(p, k, mods)
		r.ok = true
	case "scroll":
		if len(rest) < 2 {return fail("scroll \"name\" DY"), verb, false}
		dy, good := strconv.parse_f32(rest[len(rest) - 1])
		if !good {return fail("scroll \"name\" DY: DY is notches, positive is down"), verb, false}
		pos, matched, err := target(s, rest[:len(rest) - 1], verb)
		if err != "" {return fail("%s", err), verb, false}
		ui.probe_scroll_at(p, pos, dy)
		r = {ok = true, matched = matched}
	case "drag":
		if len(rest) < 3 {return fail("drag \"name\" DX DY"), verb, false}
		dx, xok := strconv.parse_f32(rest[len(rest) - 2])
		dy, yok := strconv.parse_f32(rest[len(rest) - 1])
		if !xok || !yok {return fail("drag \"name\" DX DY"), verb, false}
		pos, matched, err := target(s, rest[:len(rest) - 2], verb)
		if err != "" {return fail("%s", err), verb, false}
		drag(s, pos, dx, dy)
		r = {ok = true, matched = matched}
	case "wait":
		secs, good := strconv.parse_f32(rest[0] if len(rest) == 1 else "")
		if !good || secs <= 0 || secs > 600 {return fail("wait SECONDS (0 to 600)"), verb, false}
		for _ in 0 ..< int(secs * 60) {
			frame(s)
			time.sleep(1 * time.Millisecond)
		}
		r.ok = true
	case "resize":
		w, wok := strconv.parse_f32(rest[0] if len(rest) == 2 else "")
		h, hok := strconv.parse_f32(rest[1] if len(rest) == 2 else "")
		if !wok || !hok || w < 480 || h < 360 {return fail("resize W H, at least 480 360"), verb, false}
		p.size = {w, h}
		r.ok = true
	case "pick":
		r = pick(s, rest)
	case "pick-cancel":
		if !ui.probe_pick(p, "") {return fail("no file dialog is open"), verb, false}
		r = {ok = true, matched = "dialog cancelled"}
	case "say":
		r.ok = true
	case "done", "give-up":
		return {ok = true}, verb, true
	case:
		return fail("unknown command %q; commands: look click double-click right-click click-at hover hover-at type key scroll drag wait resize pick pick-cancel say done give-up", verb), verb, false
	}
	return
}

// text_focus is the focused text field, if the focus is on one.
text_focus :: proc(s: ^Session) -> (name: string, ok: bool) {
	t := tree_build(&s.h.p)
	for n in t.f.nodes {
		if n.id == t.focus && (n.semantics.role == .Text_Field || n.semantics.role == .Password_Field || n.semantics.role == .Combo_Box) {
			return n.semantics.label, true
		}
	}
	return "", false
}

// ---- observations --------------------------------------------------------

png_path :: proc(s: ^Session) -> string {
	return fmt.aprintf("%s/step-%03d.png", s.o.out, s.step)
}

// observe prints what a person would take in after the command: its result, how
// long the window took to settle, what changed, and with look the whole outline.
observe :: proc(s: ^Session, verb: string, r: Result, frames: int, settled: bool, full: bool, temp := context.temp_allocator) -> string {
	b := strings.builder_make(temp)
	t := tree_build(&s.h.p)
	lines := outline(&t)
	status := "ok" if r.ok else "FAILED"
	fmt.sbprintf(&b, "[%03d] %s", s.step, verb)
	if r.matched != "" {fmt.sbprintf(&b, " -> %s", r.matched)}
	fmt.sbprintf(&b, ": %s\n", status)
	if r.err != "" {fmt.sbprintf(&b, "  %s%s\n", "error: " if !r.ok else "", r.err)}
	fmt.sbprintf(&b, "  t=%.1fs, %d frame(s), %s\n", now(s), frames, "settled" if settled else "STILL CHANGING at the frame cap (an animation or a long task)")
	if s.blocked != "" {
		fmt.sbprintf(&b, "  %s\n", s.blocked)
		s.blocked = ""
	}
	if q, open := ui.probe_picking(&s.h.p); open {
		fmt.sbprintf(&b, "  NATIVE DIALOG OPEN (%v): suggested %q in %q. Answer with: pick \"<path>\" | pick | pick-cancel\n", q.kind, q.name, q.start)
	}
	if u := ui.probe_opened_url(&s.h.p); u != s.url {
		s.url = strings.clone(u)
		fmt.sbprintf(&b, "  the app asked the browser to open: %s\n", u)
	}
	if !full {
		dialogs, _ := summary(&t)
		if len(dialogs) > 0 {fmt.sbprintf(&b, "  dialog: %s\n", strings.join(dialogs, "; ", temp))}
		for n in note_lines(s) {fmt.sbprintf(&b, "  notice: %s\n", n)}
		if focus := focus_name(&t); focus != "" {fmt.sbprintf(&b, "  focus: %s\n", focus)}
		added, removed := 0, 0
		first := len(s.prev) == 0
		shown := strings.builder_make(temp)
		cores := make(map[string]bool, temp)
		for l in lines {
			cores[l.core] = true
			if !s.prev[l.core] {
				added += 1
				if added <= 10 {fmt.sbprintf(&shown, "    + %s\n", strings.trim_space(l.core))}
			}
		}
		for core in s.prev {
			if !cores[core] {
				removed += 1
				if removed <= 6 {fmt.sbprintf(&shown, "    - %s\n", strings.trim_space(core))}
			}
		}
		if first {
			fmt.sbprintf(&b, "  (no earlier look to compare with; use look to read the screen)\n")
		} else if added + removed > 0 {
			fmt.sbprintf(&b, "  changed since the last step: +%d -%d (use look for everything)\n%s", added, removed, strings.to_string(shown))
			if added > 10 || removed > 6 {fmt.sbprintf(&b, "    … and %d more\n", max(added - 10, 0) + max(removed - 6, 0))}
		} else {
			fmt.sbprintf(&b, "  nothing visible changed\n")
		}
	} else {
		path := png_path(s)
		if render.headless_png(&s.h, path) {
			fmt.sbprintf(&b, "  screenshot: %s\n", path)
		} else {
			fmt.sbprintf(&b, "  screenshot FAILED: %s\n", path)
		}
		title := ui.probe_title(&s.h.p)
		fmt.sbprintf(&b, "== window %q %.0fx%.0f, %s theme, locale %s ==\n", title, s.h.p.size.x, s.h.p.size.y, "dark" if s.model.dark else "light", s.o.locale_tag)
		if focus := focus_name(&t); focus != "" {fmt.sbprintf(&b, "focus: %s\n", focus)}
		if t.modal >= 0 {fmt.sbprintf(&b, "(a dialog is open; what is behind it cannot be reached and is not listed)\n")}
		for l, i in lines {
			if i >= OUTLINE_LINES {
				fmt.sbprintf(&b, "… outline truncated: %d more line(s); scroll, close a panel or resize to see them\n", len(lines) - i)
				break
			}
			fmt.sbprintf(&b, "%s\n", l.text)
		}
		fmt.sbprintf(&b, "== %d line(s) ==\n", min(len(lines), OUTLINE_LINES))
	}
	clear(&s.prev)
	for l in lines {s.prev[strings.clone(l.core)] = true}
	return strings.to_string(b)
}

focus_name :: proc(t: ^Tree) -> string {
	for n in t.f.nodes {
		if n.id == t.focus && t.focus != 0 {
			return fmt.tprintf("%s %q", ui.role_name(n.semantics.role), short(ui.semantic_label(t.f, n.semantics), 50))
		}
	}
	// Something has the focus but says nothing a screen reader could read.
	return "(unnamed element)" if t.focus != 0 else ""
}

Entry :: struct {
	step:     int,
	time:     f64,
	command:  string,
	matched:  string,
	ok:       bool,
	error:    string,
	frames:   int,
	settled:  bool,
	screenshot: string,
	dialogs:  []string,
	notices:  []string,
}

// ---- main ----------------------------------------------------------------

main :: proc() {
	s := new(Session)
	s.o = parse()
	if os.get_uid() == 0 {
		fmt.eprintln("usability: refusing to run as root")
		os.exit(1)
	}
	if err := os.make_directory_all(s.o.out); err != nil {
		fmt.eprintfln("usability: cannot make %s: %v", s.o.out, err)
		os.exit(1)
	}
	abs, aerr := filepath.abs(s.o.out, context.allocator)
	if aerr != nil {fmt.eprintln("usability: bad --out"); os.exit(1)}
	s.o.out = abs
	if !fixture_create(&s.f, join(s.o.out, "fixture"), s.o.unit) {os.exit(1)}
	s.f.recorder = s.o.recorder
	if !stub_start(&s.stub, join(s.o.out, "network.log"), s.o.update) {os.exit(1)}
	isolate(s)
	write_licence_state(s)
	fixture_populate(&s.f, false)
	if !scan_baseline(s) {os.exit(1)}
	fixture_populate(&s.f, true)
	s.f.initial = tree_bytes(s.f.home)

	log_path := join(s.o.out, "log.jsonl")
	lf, lerr := os.open(log_path, {.Write, .Create, .Trunc}, os.Permissions_Read_Write_All)
	if lerr != nil {fmt.eprintfln("usability: cannot write %s", log_path); os.exit(1)}
	defer os.close(lf)

	start := s.f.home if !s.o.no_scan else ""
	host_init(s, start, &s.host)
	defer app.stop(&s.host)

	view.model_init(&s.model, start, s.o.locale)
	defer view.model_destroy(&s.model)
	faces := view.fonts()
	defer delete(faces)
	fallbacks := view.fallbacks(faces)
	defer delete(fallbacks)
	data := app.data_host(&s.host)
	guarded_session = s
	data.on_command = guard_command
	render.headless_init(&s.h, view.view, &s.model, s.o.size, faces, fallbacks = fallbacks, data = &data)
	defer render.headless_destroy(&s.h)

	view.pin_theme(&s.model, s.o.dark)
	s.prev = make(map[string]bool)

	s.live = true
	print_banner(s)
	record(lf, Entry{step = 0, command = "start", ok = true})
	input: [dynamic]byte
	for {
		line, more := read_line(&input)
		text := strings.trim_space(line)
		if text != "" && text[0] != '#' || !more {
			if text == "" && !more {break}
			s.step += 1
			s.since = now(s)
			r, verb, end := run(s, text)
			frames, settled := 0, true
			if verb != "say" && verb != "done" && verb != "give-up" && verb != "" {
				frames, settled = settle(s, 800 * time.Millisecond if verb == "pick" else 150 * time.Millisecond)
			}
			out := ""
			if verb == "done" || verb == "give-up" {
				out = fmt.tprintf("[%03d] %s: session ended. fixture left at %s\n", s.step, verb, s.f.root)
			} else if verb == "say" {
				out = fmt.tprintf("[%03d] noted\n", s.step)
			} else {
				out = observe(s, verb, r, frames, settled, verb == "look")
			}
			out = unescape(out)
			fmt.print(out)
			e := Entry {
				step = s.step, time = now(s), command = text, matched = r.matched, ok = r.ok,
				error = r.err, frames = frames, settled = settled,
			}
			if verb == "look" {e.screenshot = png_path(s)}
			t := tree_build(&s.h.p)
				e.dialogs, _ = summary(&t)
			e.notices = note_lines(s)
			record(lf, e)
			//review:ignore odin-allocator-parameter main takes no parameters; the loop resets the temp arena it fills
			free_all(context.temp_allocator)
			if end {return}
		}
		if !more {break}
	}
	record(lf, Entry{step = s.step + 1, time = now(s), command = "eof", ok = true})
}

print_banner :: proc(s: ^Session) {
	state := "licensed"
	switch {
	case s.o.trial_ended: state = "Pro trial ended"
	case !s.o.licensed: state = fmt.tprintf("Pro trial, %d day(s) left", s.o.trial_days)
	}
	fmt.printfln("usability session ready: Leita %s, %.0fx%.0f, %s theme, locale %s", BUILD_VERSION, s.o.size.x, s.o.size.y, "dark" if s.model.dark else "light", s.o.locale_tag)
	fmt.printfln("fixture: %s (1 MB of it stands for 1 GB)", s.f.root)
	if seen := os.exists(journal.UNIT_PATH); seen != (s.o.recorder != "none") {
		fmt.printfln("note: this machine %s %s, so the recorder row may differ from the fixture's; start through tools/usability/run (or ux), which hides it", "has" if seen else "lacks", journal.UNIT_PATH)
	}
	fmt.printfln("licence: %s. receipt key for activation: %s", state, RECEIPT_KEY)
	fmt.printfln("the app has just opened%s. commands: look, click/double-click/right-click \"name\" [#n], click-at X Y, hover \"name\", hover-at X Y, type \"text\", key CHORD, scroll \"name\" DY, drag \"name\" DX DY, wait SECONDS, resize W H, pick \"path\", pick-cancel, say \"..\", done \"..\", give-up \"..\"", "" if !s.o.no_scan else " with no folder chosen")
}

read_line :: proc(buf: ^[dynamic]byte) -> (line: string, more: bool) {
	clear(buf)
	one: [1]byte
	for {
		n, err := os.read(os.stdin, one[:])
		if err != nil || n == 0 {return string(buf[:]), false}
		if one[0] == '\n' {return string(buf[:]), true}
		append(buf, one[0])
	}
}

record :: proc(h: ^os.File, e: Entry) {
	e := e
	data, err := json_marshal(e)
	if err == nil {
		os.write(h, data)
		os.write_string(h, "\n")
	}
}

// unescape turns the \uXXXX that %q writes for a letter outside ASCII back into
// the letter, so German, Russian and Japanese labels read as themselves.
unescape :: proc(text: string, temp := context.temp_allocator) -> string {
	if !strings.contains(text, "\\u") && !strings.contains(text, "\\U") {return text}
	b := strings.builder_make(temp)
	i := 0
	for i < len(text) {
		if text[i] == '\\' && i + 1 < len(text) && (text[i + 1] == 'u' || text[i + 1] == 'U') {
			digits := 4 if text[i + 1] == 'u' else 8
			if i + 2 + digits <= len(text) {
				if v, ok := strconv.parse_uint(text[i + 2:i + 2 + digits], 16); ok {
					strings.write_rune(&b, rune(v))
					i += 2 + digits
					continue
				}
			}
		}
		strings.write_byte(&b, text[i])
		i += 1
	}
	return strings.to_string(b)
}
