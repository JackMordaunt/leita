// The deterministic world a usability session runs in: a real folder tree under
// the session's own fixture root, so Reclaim, Trash and Clean act on real files
// that the session can inspect afterwards. Sizes are real bytes: one "unit" of
// the story (a gigabyte) is Options.unit bytes of the fixture (1 MiB by default).
package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "base:runtime"

// Piece is one folder of the fixture and what it holds: units of data in files
// named stem-NNN.ext. grows marks the folder that appears between the baseline
// scan and the session's scan, so Change has something to show.
Piece :: struct {
	dir:   string,
	units: int,
	stem:  string,
	ext:   string,
	age:   int, // days since modified; 0 leaves it fresh ("likely in use")
	grows: bool,
}

// HOME_UNITS is what the home folder holds, and DISK_UNITS the disk it is on.
// The rest of the disk (system, other users) is OTHER_UNITS, so the disk is
// 256 units with 14 free: nearly full.
HOME_UNITS :: 200
DISK_UNITS :: 256
OTHER_UNITS :: 42

PLAN := [?]Piece {
	{"Documents/Taxes", 3, "return", "pdf", 200, false},
	{"Documents/Thesis", 6, "chapter", "pdf", 90, false},
	{"Documents/Contracts", 1, "contract", "pdf", 300, false},
	{"Documents/Receipts", 4, "scan", "png", 150, false},
	{"Documents/Backups", 5, "laptop-backup", "tar", 400, false},
	{"Pictures/Camera Roll/2025-trip", 5, "IMG", "jpg", 120, false},
	{"Pictures/Camera Roll/2026-autumn", 12, "IMG", "jpg", 3, true},
	{"Pictures/Holiday 2025", 14, "IMG", "jpg", 200, false},
	{"Pictures/Screenshots", 7, "Screenshot", "png", 30, false},
	{"Videos/Family", 14, "clip", "mp4", 250, false},
	{"Videos/Screen Recordings", 10, "recording", "mkv", 20, false},
	{"Music/Albums", 9, "track", "flac", 500, false},
	{"Downloads/Installers", 12, "installer", "iso", 45, false},
	{"Downloads/Archive", 6, "archive", "zip", 180, false},
	{"Downloads/Misc", 3, "download", "bin", 10, false},
	{"Games/Steam", 22, "assets", "pak", 70, false},
	{"VirtualBox VMs/dev-box", 20, "disk", "vdi", 40, false},
	// Reclaimable. node_modules and .next of webapp are old; api-server's
	// node_modules and engine's build are fresh, so Reclaim leaves them unticked.
	{"Projects/webapp/src", 1, "app", "js", 60, false},
	{"Projects/webapp/node_modules", 11, "pkg", "bin", 90, false},
	{"Projects/webapp/.next", 2, "chunk", "js", 90, false},
	{"Projects/api-server/src", 1, "server", "js", 2, false},
	{"Projects/api-server/node_modules", 6, "pkg", "bin", 0, false},
	{"Projects/rustlib/src", 1, "lib", "rs", 80, false},
	{"Projects/rustlib/target", 7, "deps", "rlib", 60, false},
	{"Projects/engine/src", 1, "engine", "cpp", 4, false},
	{"Projects/engine/build", 5, "object", "o", 0, false},
	{".cache/pip", 3, "wheel", "whl", 75, false},
	{".cache/mozilla", 3, "cache", "bin", 40, false},
}

// TRASHED are the Trash's entries: a folder, a folder and a file.
Trash_Entry :: struct {
	name:  string,
	units: int,
	dir:   bool,
}

TRASHED := [?]Trash_Entry {
	{"old-thesis-draft", 3, true},
	{"holiday-raw", 2, true},
	{"scratch.iso", 1, false},
}

Fixture :: struct {
	root:    string, // every path the session touches is under here
	home:    string, // HOME, and what is scanned: a short bind mount of real when run provides one
	real:    string, // where home really is: root/home, or what root/home links to
	recorder: string, // none | installed-stopped | running: what systemctl says of leita-journal
	state:   string, // history, settings, licence
	bin:     string, // stand-ins for programs that would open a real desktop
	exports: string, // where reports are saved
	unit:    int,
	initial: u64, // bytes of regular files under home when the session began
}

// fixture_create makes root, a directory that must not exist yet.
fixture_create :: proc(f: ^Fixture, root: string, unit: int, allocator := context.allocator, temp := context.temp_allocator) -> (ok: bool) {
	if os.exists(root) {
		fmt.eprintfln("usability: %s exists; the fixture root must be new (use a fresh --out)", root)
		return false
	}
	f.root, f.unit = root, unit
	f.real = join_in(allocator, root, "home")
	f.home = f.real
	f.state = join_in(allocator, root, "state")
	f.bin = join_in(allocator, root, "bin")
	f.exports = join_in(allocator, root, "exports")
	for d in ([]string{f.root, f.real, f.state, f.bin, f.exports}) {
		if err := os.make_directory_all(d); err != nil {
			fmt.eprintfln("usability: cannot make %s: %v", d, err)
			return false
		}
	}
	// The window's breadcrumb is the path of what it scans, and the real one is
	// deep under /tmp. The run script binds home at a short path (the app resolves
	// symbolic links, so only a mount shortens it) and says where in these two.
	short, source := os.get_env("USABILITY_HOME", temp), os.get_env("USABILITY_HOME_SRC", temp)
	if short != "" && source != "" && os.is_dir(short) && os.is_dir(source) {
		os.remove(f.real)
		if os.symlink(source, f.real) == nil {
			f.real = strings.clone(source, allocator)
			f.home = strings.clone(short, allocator)
		} else {
			os.make_directory(f.real)
		}
	}
	return true
}

// join_in joins parts with "/" into allocator.
join_in :: proc(allocator: runtime.Allocator, parts: ..string) -> string {
	return strings.join(parts, "/", allocator)
}

//review:ignore odin-allocator-parameter a variadic parameter must be last, so no defaulted allocator can follow it
//review:ignore odin-allocator-contract the same: the result is heap-made and no allocator parameter can follow the variadic one
join :: proc(parts: ..string) -> string {
	return strings.join(parts, "/")
}

// fixture_populate writes the tree. With growth false it leaves out the folder
// that grows: the day-0 baseline. Called again with growth true it adds it.
fixture_populate :: proc(f: ^Fixture, growth: bool, allocator := context.allocator) {
	if !growth {
		for p in PLAN {
			if !p.grows {fill(f, p)}
		}
		for dir, name in project_markers() {
			write(join_in(allocator, f.home, dir, name), marker_text(name))
		}
		os.make_directory_all(join_in(allocator, f.home, "Projects/rustlib/target"))
		write(join_in(allocator, f.home, "Projects/rustlib/target/CACHEDIR.TAG"), "Signature: 8a477f597d28d172789f06886806bc55\n# cache directory tag created by cargo\n")
		write(join_in(allocator, f.home, "Projects/engine/build/CMakeCache.txt"), "# CMake cache\n")
		trash_populate(f)
		stubs_write(f)
	} else {
		for p in PLAN {
			if p.grows {fill(f, p)}
		}
	}
	// Ages last: a folder's modification time moves when it gains a file.
	for p in PLAN {
		if p.grows == growth {age(f, p)}
	}
}

@(private = "file")
project_markers :: proc(temp := context.temp_allocator) -> map[string]string {
	m := make(map[string]string, temp)
	m["Projects/webapp"] = "package.json"
	m["Projects/api-server"] = "package.json"
	m["Projects/rustlib"] = "Cargo.toml"
	m["Projects/engine"] = "CMakeLists.txt"
	return m
}

@(private = "file")
marker_text :: proc(name: string) -> string {
	switch name {
	case "package.json": return "{\"name\": \"project\", \"version\": \"1.0.0\"}\n"
	case "Cargo.toml": return "[package]\nname = \"rustlib\"\nversion = \"0.1.0\"\n"
	}
	return "cmake_minimum_required(VERSION 3.20)\nproject(engine)\n"
}

write :: proc(path, text: string) {
	os.make_directory_all(dir_of(path))
	_ = os.write_entire_file(path, text)
}

dir_of :: proc(path: string) -> string {
	i := strings.last_index_byte(path, '/')
	return path[:i] if i >= 0 else "."
}

// fill writes p's data as real, fully allocated files of at most 4 units each.
@(private = "file")
fill :: proc(f: ^Fixture, p: Piece, temp := context.temp_allocator) {
	dir := join_in(temp, f.home, p.dir)
	os.make_directory_all(dir)
	left := p.units * f.unit
	piece := max(f.unit * 4, 1)
	buf := make([]byte, piece * 2, temp)
	// File sizes differ, in a folder and across folders, so no two of the
	// largest tie: tenths of a unit, in an order that starts differently per folder.
	sizes := [?]int{39, 31, 23, 37, 19, 27, 34}
	offset := 0
	for c in transmute([]byte)p.dir {offset = (offset * 31 + int(c)) % 1009}
	for i in 1 ..= 1 << 20 {
		if left <= 0 {break}
		step := sizes[(i + offset) % len(sizes)] * f.unit / 10 + ((i * 131 + offset * 17) % 997) * 53
		n := min(left, max(step, 1))
		_ = os.write_entire_file(fmt.aprintf("%s/%s-%03d.%s", dir, p.stem, i, p.ext, allocator = temp), buf[:n])
		left -= n
	}
}

// age sets the modification time of p's folder and what it directly holds to
// age days ago: Reclaim calls anything touched in the last 7 days likely in use.
@(private = "file")
age :: proc(f: ^Fixture, p: Piece, temp := context.temp_allocator) {
	if p.age <= 0 {return}
	dir := join_in(temp, f.home, p.dir)
	then := time.time_add(time.now(), -time.Duration(p.age) * 24 * time.Hour)
	if entries, err := os.read_all_directory_by_path(dir, temp); err == nil {
		for e in entries {os.change_times(e.fullpath, then, then)}
	}
	os.change_times(dir, then, then)
}

// trash_populate fills the freedesktop.org Trash under HOME's XDG data folder.
@(private = "file")
trash_populate :: proc(f: ^Fixture, temp := context.temp_allocator) {
	root := join_in(temp, f.home, ".local/share/Trash")
	os.make_directory_all(join_in(temp, root, "files"))
	os.make_directory_all(join_in(temp, root, "info"))
	for t in TRASHED {
		item := join_in(temp, root, "files", t.name)
		bytes := t.units * f.unit
		if t.dir {
			os.make_directory_all(item)
			_ = os.write_entire_file(join_in(temp, item, "contents.bin"), make([]byte, bytes, temp))
		} else {
			_ = os.write_entire_file(item, make([]byte, bytes, temp))
		}
		write(
			join_in(temp, root, "info", fmt.aprintf("%s.trashinfo", t.name, allocator = temp)),
			fmt.aprintf("[Trash Info]\nPath=%s/Documents/%s\nDeletionDate=2026-10-30T09:00:00\n", f.home, t.name, allocator = temp),
		)
	}
	// The Trash was filled long ago.
	then := time.time_add(time.now(), -30 * 24 * time.Hour)
	for t in TRASHED {os.change_times(join_in(temp, root, "files", t.name), then, then)}
	os.change_times(join_in(temp, root, "files"), then, then)
}

// stubs_write puts programs the app may run first on PATH, so none of them can
// open a window on a real desktop, install a job or ask for a password. Each
// logs its command line to log. gio, xdg-open and dbus-send claim success;
// pkexec and systemctl refuse.
@(private = "file")
stubs_write :: proc(f: ^Fixture, temp := context.temp_allocator) {
	// The installed build an update check compares with the release: the same
	// bytes as the stub's asset (stub.odin), so the current release is current.
	_ = os.write_entire_file(join_in(temp, f.bin, ASSET), ASSET_TEXT, os.Permissions_Read_All + {.Write_User, .Execute_User})
	log := join_in(temp, dir_of(f.root), "external.log")
	for name in ([]string{"gio", "xdg-open", "dbus-send", "pkexec", "systemctl"}) {
		code := 0 if name == "gio" || name == "xdg-open" || name == "dbus-send" else 1
		script := fmt.aprintf("#!/bin/sh\necho \"%s $*\" >> '%s'\nexit %d\n", name, log, code, allocator = temp)
		if name == "systemctl" {
			// Consistent with the recorder the session asked for: no unit
			// (is-enabled: disabled, is-active: inactive), or one that runs.
			on := f.recorder == "running"
			script = fmt.aprintf(
				"#!/bin/sh\necho \"systemctl $*\" >> '%s'\ncase \"$1\" in\n  is-active) echo %s; exit %d ;;\n  is-enabled) echo %s; exit %d ;;\nesac\nexit 1\n",
				log, "active" if on else "inactive", 0 if on else 3, "enabled" if on else "disabled", 0 if on else 1,
				allocator = temp,
			)
		}
		_ = os.write_entire_file(join_in(temp, f.bin, name), script, os.Permissions_Read_All + {.Write_User, .Execute_User, .Execute_Group, .Execute_Other})
	}
}

// tree_bytes is the size of every regular file under path.
tree_bytes :: proc(path: string, temp := context.temp_allocator) -> (total: u64) {
	entries, err := os.read_all_directory_by_path(path, temp)
	if err != nil {return 0}
	for e in entries {
		if e.type == .Directory {
			total += tree_bytes(e.fullpath, temp = temp)
		} else if e.type == .Regular {
			total += u64(e.size)
		}
	}
	return
}

// inside is whether path names something within the fixture root, once ".." is
// resolved; the only paths the driver lets a command name.
inside :: proc(f: ^Fixture, path: string, temp := context.temp_allocator) -> bool {
	root := f.root
	if f.home != f.real && strings.has_prefix(path, f.home) {root = f.home}
	if !strings.has_prefix(path, root) {return false}
	rest := path[len(root):]
	if rest != "" && rest[0] != '/' {return false}
	for part in strings.split(rest, "/", temp) {
		if part == ".." {return false}
	}
	return true
}
