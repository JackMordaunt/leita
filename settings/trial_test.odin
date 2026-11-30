package leita_settings

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import jm_path "jm:path"

import "../licence"

// The trial's start is kept in the store as well as the first-use file, so
// deleting the file gives it back rather than starting the trial again.
@(test)
the_store_keeps_the_trial_start_when_the_file_is_deleted :: proc(t: ^testing.T) {
	dir, derr := jm_path.make_directory_temp("", "leita-trial-*", context.temp_allocator)
	testing.expect(t, derr == nil)
	defer os.remove_all(dir)
	kept, _ := filepath.join({dir, "data", "history.db"}, context.temp_allocator)
	now := time.unix(1_800_000_000, 0)

	testing.expect_value(t, time.to_unix_seconds(trial_began(kept, now)), 1_800_000_000)
	file := licence.path_beside(kept, context.temp_allocator, licence.FIRST_USE)
	testing.expect(t, os.remove(file) == nil)
	later := time.time_add(now, 40 * licence.DAY)
	testing.expect_value(t, time.to_unix_seconds(trial_began(kept, later)), 1_800_000_000)
	testing.expect(t, os.exists(file), "the file is written again")

	st: Store
	testing.expect(t, open(&st, licence.path_beside(kept, context.temp_allocator, FILE)) == nil)
	defer close(&st)
	start, found := get(&st, TRIAL, context.temp_allocator)
	testing.expect(t, found)
	testing.expect_value(t, start, "1800000000")
	testing.expect_value(t, trial_began("", now), licence.TRIAL_OVER)
}

// Reading the store does not mint. Begin does, once, and an expired start stays.
@(test)
reading_the_trial_does_not_mint_and_begin_does_not_restart_it :: proc(t: ^testing.T) {
	dir, derr := jm_path.make_directory_temp("", "leita-trial-read-*", context.temp_allocator)
	testing.expect(t, derr == nil)
	defer os.remove_all(dir)

	kept, _ := filepath.join({dir, "data", "history.db"}, context.temp_allocator)
	now := time.unix(1_800_000_000, 0)
	file := licence.path_beside(kept, context.temp_allocator, licence.FIRST_USE)

	start, state := trial_read(kept, now)
	testing.expect_value(t, state, licence.Evaluation.None)
	testing.expect_value(t, start, licence.TRIAL_OVER)
	testing.expect(t, !os.exists(file), "reading writes no first-use file")

	start, state = trial_begin(kept, now)
	testing.expect_value(t, state, licence.Evaluation.Open)
	testing.expect_value(t, time.to_unix_seconds(start), 1_800_000_000)
	later := time.time_add(now, 2 * licence.DAY)
	start, state = trial_begin(kept, later)
	testing.expect_value(t, time.to_unix_seconds(start), 1_800_000_000)
	testing.expect_value(t, state, licence.Evaluation.Open)

	// Past the 30 days the same stamp is over. Begin does not move it.
	expired := time.time_add(now, 40 * licence.DAY)
	start, state = trial_read(kept, expired)
	testing.expect_value(t, state, licence.Evaluation.Over)
	testing.expect_value(t, time.to_unix_seconds(start), 1_800_000_000)
	start, state = trial_begin(kept, expired)
	testing.expect_value(t, state, licence.Evaluation.Over)
	testing.expect_value(t, time.to_unix_seconds(start), 1_800_000_000)
	data, _ := os.read_entire_file(file, context.temp_allocator)
	testing.expect_value(t, strings.trim_space(string(data)), "1800000000")

	// The second begin moved the seen clock forward. Reading at `now` is a
	// rollback, so the result is Over with no start. An older number written
	// into the file is not copied over the stored start, and begin does not
	// mint today.
	planted := fmt.tprintf("%d\n", time.to_unix_seconds(time.time_add(now, -40 * licence.DAY)))
	testing.expect(t, os.write_entire_file(file, planted) == nil)
	start, state = trial_read(kept, now)
	testing.expect_value(t, state, licence.Evaluation.Over)
	testing.expect_value(t, start, licence.TRIAL_OVER)
	start, state = trial_begin(kept, now)
	testing.expect_value(t, state, licence.Evaluation.Over)
	testing.expect_value(t, start, licence.TRIAL_OVER)
	data, _ = os.read_entire_file(file, context.temp_allocator)
	testing.expect_value(t, string(data), planted)
	st: Store
	testing.expect(t, open(&st, licence.path_beside(kept, context.temp_allocator, FILE)) == nil)
	kept_stamp, found := get(&st, TRIAL, context.temp_allocator)
	close(&st)
	testing.expect(t, found)
	testing.expect_value(t, kept_stamp, "1800000000")
}
