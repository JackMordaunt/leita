package leita_app

import "core:fmt"
import "core:os"
import "core:testing"

import "../../history"
import "../query"

// The record names what each action did, so the window can tell a move to the
// Trash from a deletion, and a store that would not open is named with its reason.
@(test)
the_record_carries_each_actions_kind_and_a_missing_stores_reason :: proc(t: ^testing.T) {
	dir := fmt.tprintf("/tmp/leita-record-kind-%d", os.get_pid())
	_ = os.make_directory(dir)
	defer os.remove_all(dir)

	path := fmt.tprintf("%s/history.db", dir)
	st: history.Store
	testing.expect(t, history.open(&st, path) == nil)
	defer history.close(&st)

	done := []history.Action {
		{1, .Trash, "/a", "", 1, false},
		{2, .Rename, "/b", "c", 1, false},
		{3, .Delete, "/d", "", 1, false},
		{4, .Empty_Trash, "/e", "", 1, false},
	}
	testing.expect(t, history.record(&st, done) == nil)
	d := Desk {
		history = &st,
	}
	r := record_answer(&d)
	testing.expect(t, r.kept)
	testing.expect_value(t, len(r.actions), 4)
	// Newest first.
	kinds := [4]query.Action_Kind{.Empty_Trash, .Delete, .Rename, .Trash}
	for k, i in kinds {
		if i < len(r.actions) {
			testing.expect_value(t, r.actions[i].kind, k)
		}
	}

	missing := Desk {
		history_wanted  = "/x/history.db",
		history_problem = "unable to open",
	}
	got := record_answer(&missing)
	testing.expect(t, !got.kept)
	testing.expect_value(t, got.store, "/x/history.db")
	testing.expect_value(t, got.why, "unable to open")
}

@(test)
database_path_follows_the_open_history_store :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "leita-database-*", context.temp_allocator)
	if !testing.expect(t, err == nil) {
		return
	}
	defer os.remove_all(dir)

	path := fmt.tprintf("%s/custom.db", dir)
	d: Desk
	defer history_close(&d)

	testing.expect_value(t, database_path(&d), "")
	history_open(&d, path)
	// SQLite names the file by its full path as the system spells it: with
	// links resolved on macOS, whose temp directory is under the /var link,
	// and with backslashes on Windows.
	full, full_err := os.get_absolute_path(path, context.temp_allocator)
	testing.expect(t, full_err == nil)
	testing.expect_value(t, database_path(&d), full)
	history_close(&d)
	history_open(&d, ":memory:")
	testing.expect_value(t, database_path(&d), "")
}
