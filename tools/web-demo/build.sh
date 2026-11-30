#!/usr/bin/env bash
# Recreate the investigated overlay only; does not build or change the checkout.
set -eu
src=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
mkdir -p "$out/jm" "$out/main"
rsync -a --exclude='*_test.odin' --exclude='vendor' --exclude='lib' "$src/jm/" "$out/jm/"
rsync -a --exclude='jm' --exclude='.git' --exclude='build' --exclude='*_test.odin' --exclude='vendor' "$src/" "$out/"
rm -f "$out/jm/ui/record.odin" "$out/jm/ui/timeline.odin"
OUT="$out" python3 <<'PY'
import os
from pathlib import Path
root = Path(os.environ['OUT'])
def edit(path, pairs):
    p = root / path
    s = p.read_text()
    for a, b in pairs:
        if a not in s:
            raise SystemExit(f'{path}: expected text missing: {a!r}')
        s = s.replace(a, b)
    p.write_text(s)
edit('jm/ui/debug.odin', [('import "core:os"', ''), ('v := os.get_env(buf[:], DEBUG_ENV)', 'v := ""; _ = buf')])
p = root / 'gui/view/settings.odin'
s = p.read_text().replace('import "../app"', '').replace('return app.title_bar_mode(choice)', 'return .System if choice == .System else .Drawn')
p.write_text(s)
edit('gui/view/view.odin', [('import "core:os"', ''), ('import "core:path/filepath"', 'import filepath "../../webpath"'), ('if os.exists(file) {', 'if false {'), ('m.buy_url = os.get_env("LEITA_BUY_URL", context.allocator)', 'm.buy_url = ""')])
edit('gui/view/search.odin', [('import "core:path/filepath"', 'import filepath "../../webpath"')])
edit('gui/msg/locale.odin', [('import "core:os"', ''), ('os.get_env(name, context.temp_allocator)', '""'), ('os.get_env("LANGUAGE", context.temp_allocator)', '""')])
edit('jm/ui/inspect.odin', [('import "core:path/filepath"', 'import filepath "../../webpath"')])
edit('gui/view/export.odin', [('import "../files"', ''), ('files.report_stem(prog.target, time.now())', '"leita-report"')])
edit('kinds/kinds.odin', [('import "core:path/filepath"', 'import filepath "../webpath"')])
p = root / 'jm/timefmt/timefmt.odin'
s = p.read_text().replace('import "core:time/timezone"', '')
a = s.index('local_parts :: proc'); b = s.index('// ---- internals', a)
p.write_text(s[:a] + 'local_parts :: proc(t: time.Time) -> Parts { return utc_parts(t) }\nregion_parts :: proc(t: time.Time, region: ^datetime.TZ_Region) -> Parts { return utc_parts(t) }\n\n' + s[b:])
p = root / 'webpath/path.odin'; p.parent.mkdir(exist_ok=True)
p.write_text('''package webpath
import "core:strings"
base :: proc(s: string) -> string { i := strings.last_index_byte(s, '/'); return s[i+1:] }
ext :: proc(s: string) -> string { b := base(s); i := strings.last_index_byte(b, '.'); return b[i:] if i >= 0 else "" }
''')
(root / 'main/main.odin').write_text('''package main
import "../gui/view"
import "jm:ui"
main :: proc() {
 m: view.Model
 view.model_init(&m, "/")
 p: ui.Probe
 ui.probe_init(&p, view.view, &m, {1280,820})
 ui.probe_frame(&p)
}
''')
PY
OUT="$out" python3 <<'PYCODE'
import os
from pathlib import Path
root = Path(os.environ['OUT'])
p = root / 'jm/ui/primer/relative_time.odin'
s = p.read_text().replace('import "core:time/timezone"','').replace('import "base:runtime"','')
a = s.index('zone_offset_ms :: proc'); b = s.index('// local_civil',a)
s = s[:a] + 'zone_offset_ms :: proc(t: time.Time, zone: ^datetime.TZ_Region) -> (offset: i64, name: string) { return 0, "UTC" }\n\n' + s[b:]
a = s.index('user_zone :: proc'); b = s.index('// relative_time is',a)
s = s[:a] + 'user_zone :: proc() -> ^datetime.TZ_Region { return nil }\n\n' + s[b:]
p.write_text(s)
p = root / 'jm/ui/design/icons.odin'
s = p.read_text().replace('import "core:mem/virtual"','').replace('arena:  virtual.Arena,','arena:  rawptr,').replace('a: ^virtual.Arena','a: ^rawptr').replace('return virtual.arena_allocator(a)','return runtime.default_wasm_allocator()')
p.write_text(s)
p = root / 'jm/ui/primer/icons.odin'
s = p.read_text().replace('import "core:mem/virtual"','import "base:runtime"').replace('custom_arena: virtual.Arena','custom_arena: rawptr').replace('a := virtual.arena_allocator(&custom_arena)','a := runtime.default_wasm_allocator()')
p.write_text(s)
PYCODE
cp "$src/tools/web-demo/frame_arena.odin.inc" "$out/jm/ui/ops/frame_arena.odin"
cp "$src/tools/web-demo/host.odin" "$src/tools/web-demo/render.odin" "$out/main/"
rm "$out/main/main.odin"
mkdir -p "$src/build/web-demo"
odin build "$out/main" -target:js_wasm32 -collection:jm="$out/jm" -out:"$src/build/web-demo/leita.wasm" -o:speed
cp "$src/tools/web-demo/index.html" "$src/tools/web-demo/browser.js" "$src/build/web-demo/"
cp "$(odin root)/core/sys/wasm/js/odin.js" "$src/build/web-demo/odin.js"
{
 printf 'Working-tree snapshot; uncommitted changes are included.\n'
 printf 'leita HEAD: '; git -C "$src" rev-parse HEAD
 printf 'jm HEAD: '; git -C "$src/jm" rev-parse HEAD
 printf 'Odin: '; odin version
 printf 'leita tracked changes: '; if test -n "$(git -C "$src" status --porcelain --untracked-files=no)"; then echo yes; else echo no; fi
 printf 'leita tracked diff sha256: '; git -C "$src" diff HEAD --binary | sha256sum | cut -d' ' -f1
 printf 'jm tracked diff sha256: '; git -C "$src/jm" diff HEAD --binary | sha256sum | cut -d' ' -f1
 printf 'jm tracked changes: '; if test -n "$(git -C "$src/jm" status --porcelain --untracked-files=no)"; then echo yes; else echo no; fi
 (cd "$src/tools/web-demo" && sha256sum build.sh host.odin render.odin frame_arena.odin.inc index.html browser.js)
 (cd "$src/build/web-demo" && sha256sum index.html browser.js odin.js leita.wasm)
} > "$src/build/web-demo/build-manifest.txt"
