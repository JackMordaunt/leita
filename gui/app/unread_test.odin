package leita_app

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import jm_path "jm:path"
import "../../scan"
import "../../walk"
import "../query"

@(test)
unread_paths_include_every_flagged_directory_and_reject_old_scans :: proc(t: ^testing.T) {
	dir, err := jm_path.make_directory_temp("", "leita-unread-*", context.temp_allocator)
	testing.expect(t, err == nil)
	defer os.remove_all(dir)
	for i in 0 ..< 29 {
		testing.expect(t, os.make_directory(fmt.tprintf("%s/folder-%02d", dir, i)) == nil)
	}
	s: Scan
	testing.expect_value(t, scan.tree_init(&s.tree), scan.Error.None)
	defer scan.tree_destroy(&s.tree)
	testing.expect_value(t, walk.read(dir, &s.tree, {workers = 1}), walk.Error.None)
	s.grown = true
	for i in u32(0) ..< scan.slots(&s.tree) {
		n := scan.node(&s.tree, i)
		if n != nil && strings.has_prefix(scan.name_of(&s.tree, i), "folder-") && scan.name_of(&s.tree, i) != "folder-28" {
			scan.mark_unread(&s.tree, i, .Permission if scan.name_of(&s.tree, i) == "folder-00" else .IO)
		}
	}
	d := Desk{scan = &s, generation = 7}
	r := unread_folders(&d, query.Unread_Folders{generation = 7})
	testing.expect_value(t, len(r.paths), 28)
	testing.expect_value(t, len(r.nodes), 28)
	for ii in 0 ..< 28 {
		wanted := fmt.tprintf("%s%sfolder-%02d", dir, scan.SEPARATOR, ii)
		found := false
		for path, jj in r.paths {
			if path == wanted {
				testing.expect_value(t, r.reasons[jj], query.Unread_Reason.Permission if ii == 0 else .IO)
				testing.expect_value(t, scan.path(&s.tree, r.nodes[jj], context.temp_allocator), path)
				found = true
			}
		}
		testing.expectf(t, found, "missing %s", wanted)
	}
	stale := unread_folders(&d, query.Unread_Folders{generation = 6})
	testing.expect_value(t, len(stale.paths), 0)
	testing.expect_value(t, len(stale.nodes), 0)
}
