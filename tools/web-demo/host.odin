// Browser host for the real Leita view. All names and sizes here are fictional.
package main

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:unicode/utf8"
import "jm:ui"
import "jm:ui/ops"
//review:ignore odin-check this file builds in the overlay build.sh makes, where ../gui is a sibling; it is not a package of its own
import "../gui/command"
//review:ignore odin-check this file builds in the overlay build.sh makes, where ../gui is a sibling; it is not a package of its own
import "../gui/query"
//review:ignore odin-check this file builds in the overlay build.sh makes, where ../gui is a sibling; it is not a package of its own
import "../gui/view"

Node :: struct { name: string, parent: u32, bytes: u64, dir: bool }
GiB :: u64(1024 * 1024 * 1024)
nodes := [?]Node {
 {}, {"Example disk", 1, 300 * GiB, true},
 {"Users", 1, 150 * GiB, true}, {"Applications", 1, 80 * GiB, true}, {"Library", 1, 50 * GiB, true}, {"System", 1, 20 * GiB, true},
 {"alex", 2, 150 * GiB, true}, {"Photos", 6, 55 * GiB, true}, {"Projects", 6, 45 * GiB, true}, {"Downloads", 6, 30 * GiB, true}, {"Documents", 6, 20 * GiB, true},
 {"Photos Library", 7, 40 * GiB, false}, {"Trips", 7, 15 * GiB, true},
 {"client-app", 8, 25 * GiB, true}, {"website", 8, 20 * GiB, true},
 {"Archive.zip", 9, 20 * GiB, false}, {"Installer.dmg", 9, 10 * GiB, false},
 {"Design", 10, 12 * GiB, true}, {"Notes", 10, 8 * GiB, true},
 {"Editor.app", 3, 40 * GiB, true}, {"Games", 3, 40 * GiB, true},
 {"Caches", 4, 30 * GiB, true}, {"Support", 4, 20 * GiB, true},
}
foreign import browser_state "env"
foreign browser_state {
 @(link_name = "state") send_state :: proc "c" (ptr: rawptr, length: i32) ---
 @(link_name = "notice") send_notice :: proc "c" (ptr: rawptr, length: i32) ---
}

model: view.Model
probe: ui.Probe
started: bool
last_mode: view.Mode
rejected_notice: query.Notice

warn :: proc(message: string) { send_notice(raw_data(message), i32(len(message))) }

// Reject unsupported requests before the next frame, so the real view cannot
// remain on a spinner waiting for a browser host that cannot perform them.
reject_unsupported :: proc() {
 message := ""
 switch {
 case model.export_open:
  model.export_open = false
  message = "Report export is disabled in this demo."
 case model.searching:
  model.searching, model.search_focus = false, false
  ui.text_set(&model.search, "")
  message = "Search is disabled in this demo."
 case model.mode == .Reclaim:
  model.mode = last_mode
  message = "Reclaim is disabled in this demo."
 case model.licence_open:
  model.licence_open = false
  message = "This feature is disabled in this demo." if model.licence_why != nil else "Licence management is disabled in this demo."
 case model.monitor_open:
  model.monitor_open = false
  message = "Monitoring is disabled in this demo."
 case model.record_open:
  model.record_open = false
  message = "Activity history is disabled in this demo."
 case model.updates_open:
  model.updates_open = false
  message = "Updates are disabled in this demo."
 }
 if model.mode != .Reclaim {last_mode = model.mode}
 if message != "" {warn(message)}

 pick, picking := ui.probe_picking(&probe)
 if picking {
  // A cancelled Picked event ends export_picking; Pick_Failed instead asks
  // the desktop host to save a fallback report, which the demo cannot do.
  _ = ui.probe_pick(&probe, "")
  switch pick.kind {
  case .Folder: warn("Choosing a folder is disabled in this demo. Explore the example disk instead.")
  case .Save: warn("Saving files is disabled in this demo.")
  case .File: warn("Opening files is disabled in this demo.")
  }
 }
 for item in ui.probe_commands(&probe) {
  request, ok := ui.command_as(item, command.Command)
  if !ok {warn("This action is disabled in this demo."); continue}
  handled := false
  #partial switch v in request {
  case command.Export:
   _ = v
   handled = true
   // Export's native wait ends only when the host's notice id changes.
   rejected_notice = {id = rejected_notice.id + 1, failed = true, text = "Report export is disabled in this demo."}
   warn(rejected_notice.text)
  case command.Scan, command.Stop: handled = true; warn("Scanning is disabled in this demo. Explore the example disk instead.")
  case command.Theme, command.Language, command.Title_Bar: handled = true; warn("This setting is not saved in the demo.")
  }
  if !handled {warn("This desktop action is disabled in this demo.")}
 }
 if len(probe.clipboard) > 0 {
  clear(&probe.clipboard)
  warn("Copying to the clipboard is disabled in this demo.")
 }
 if ui.probe_opened_url(&probe) != "" {
  clear(&probe.opened)
  warn("Opening external links is disabled in this demo.")
 }
}

root_of :: proc(dir: u32) -> u32 { return 1 if dir == query.ROOT || dir == 0 || int(dir) >= len(nodes) else dir }
crumbs_of :: proc(dir: u32) -> []query.Crumb {
 d := root_of(dir); rev: [32]query.Crumb; n := 0
 for n < len(rev) { rev[n] = {d, nodes[d].name}; n += 1; if d == 1 {break}; d = nodes[d].parent }
 //review:ignore odin-allocator-parameter the browser shim runs one frame at a time on the temp allocator the overlay resets, as its host calls expect
 out := make([]query.Crumb, n, context.temp_allocator)
 for i in 0..<n { out[i] = rev[n-i-1] }
 return out
}
answer :: proc() {
 dir := root_of(model.dir); crumbs := crumbs_of(dir)
 entries := make([dynamic]query.Entry, context.temp_allocator)
 //review:ignore odin-allocator-parameter the browser shim runs one frame at a time on the temp allocator the overlay resets, as its host calls expect
 arcs := make([dynamic]query.Arc, context.temp_allocator)
 for n, id in nodes {
  if id < 2 || n.parent != dir {continue}
  append(&entries, query.Entry{node = u32(id), name = n.name, bytes = n.bytes, directory = n.dir, was = -1})
 }
 start: f32
 for e, branch in entries {
  sweep := f32(e.bytes) / f32(nodes[dir].bytes)
  parent_idx := len(arcs)
  append(&arcs, query.Arc{node = e.node, name = e.name, bytes = e.bytes, directory = e.directory, depth = 1, branch = u8(branch), start = start, sweep = sweep, up = -1, was = -1})
  child_start := start
  for child, id in nodes {
   if child.parent != e.node || id < 2 {continue}
   share := f32(child.bytes) / f32(nodes[dir].bytes)
   append(&arcs, query.Arc{node = u32(id), name = child.name, bytes = child.bytes, directory = child.dir, depth = 2, branch = u8(branch), start = child_start, sweep = share, up = i32(parent_idx), was = -1})
   child_start += share
  }
  start += sweep
 }
 ui.probe_deliver(&probe, query.Progress{}, query.Progress_Result{generation = 1, state = .Done, target = "Example disk", engine = "synthetic", nodes = u64(len(nodes)-2), bytes = nodes[1].bytes, disk_total = 500 * GiB, disk_free = 200 * GiB, notice = rejected_notice})
 ui.probe_deliver(&probe, query.Settings{}, query.Settings_Result{})
 ui.probe_deliver(&probe, query.Listing{generation = 1, dir = model.dir}, query.Listing_Result{generation = 1, dir = dir, crumbs = crumbs, bytes = nodes[dir].bytes, was = -1, entries = entries[:]})
 ui.probe_deliver(&probe, query.Rings{generation = 1, dir = model.dir}, query.Rings_Result{generation = 1, dir = dir, crumbs = crumbs, bytes = nodes[dir].bytes, was = -1, arcs = arcs[:]})
 files := [2]query.File{{node = 11, parent = 7, path = "Users/alex/Photos/Photos Library", bytes = 40 * GiB, was = -1}, {node = 15, parent = 9, path = "Users/alex/Downloads/Archive.zip", bytes = 20 * GiB, was = -1}}
 ui.probe_deliver(&probe, query.Largest{generation = 1}, query.Largest_Result{files = files[:]})
}

main :: proc() {}
@(export) leita_init :: proc "c" (w, h: f32) {
 context = runtime.default_context()
 if started {return}; started = true
 view.model_init(&model, "Example disk")
 ui.probe_init(&probe, view.view, &model, {w, h})
 probe.shaper = browser_shaper()
 answer(); ui.probe_frame(&probe); answer(); ui.probe_frame(&probe)
}
@(export) leita_frame :: proc "c" (w, h, dt: f32) {
 context = runtime.default_context()
 if !started {return}
 probe.size = {w,h}; probe.dt = clamp(dt, 0, 0.1)
 answer(); ui.probe_frame(&probe)
 reject_unsupported()
 paint(ui.probe_current(&probe), w, h)
 state := strings.concatenate({"{", fmt.tprintf("\"dir\":%d,\"name\":%q,\"mode\":%d,\"export_open\":%s,\"export_pending\":%s", root_of(model.dir), nodes[root_of(model.dir)].name, model.mode, "true" if model.export_open else "false", "true" if (model.export_open || model.export_picking || model.export_sent != nil) else "false"), "}"}, context.temp_allocator)
 send_state(raw_data(state), i32(len(state)))
 //review:ignore odin-allocator-parameter the browser shim runs one frame at a time on the temp allocator the overlay resets, as its host calls expect
 free_all(context.temp_allocator)
}
@(export) leita_pointer :: proc "c" (kind: i32, x,y: f32, button: i32, dx,dy: f32, mods: i32) {
 context = runtime.default_context()
 if !started {return}
 if kind != 0 && kind != 1 && kind != 2 && kind != 5 {return}
 ui.router_push(&probe.router, {kind = ops.Event_Kind(kind), pos = {x,y}, button = ops.Button(clamp(button,0,2)), scroll = {dx,dy}, mods = transmute(ui.Mods)u8(mods), clicks = 1})
}
@(export) leita_key :: proc "c" (code, mods, down: i32) {
 context = runtime.default_context()
 if !started || code < 0 || code > i32(max(ops.Key)) {return}
 ui.router_push(&probe.router, {kind = .Key if down != 0 else .Key_Up, key = ops.Key(code), mods = transmute(ui.Mods)u8(mods)})
}
@(export) leita_text :: proc "c" (cp: u32) {
 context = runtime.default_context()
 if !started {return}
 buf, n := utf8.encode_rune(rune(cp))
 ui.router_push(&probe.router, {kind = .Text, text = string(buf[:n])})
 ui.probe_frame(&probe)
}
