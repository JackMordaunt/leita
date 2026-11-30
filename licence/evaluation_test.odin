package leita_licence

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"

// Reading an empty machine does not start the evaluation or write trial-seen.
// Begin mints once, through first_use, and a second begin does not move it.
@(test)
reading_does_not_start_an_evaluation_and_begin_mints_once :: proc(t: ^testing.T) {
	dir, path := trial_dir(t)
	defer os.remove_all(dir)

	memo: Memo
	now := time.unix(1_800_000_000, 0)
	seen, _ := filepath.join({filepath.dir(path), TRIAL_SEEN}, context.temp_allocator)

	start, state := evaluation_read(path, memo_ledger(&memo), now)
	testing.expect_value(t, state, Evaluation.None)
	testing.expect_value(t, start, TRIAL_OVER)
	testing.expect(t, !os.exists(path), "reading writes no first-use file")
	testing.expect(t, !os.exists(seen), "reading writes no trial-seen file")
	testing.expect(t, !memo.found, "reading writes no setting")

	start, state = evaluation_begin(path, memo_ledger(&memo), now)
	testing.expect_value(t, state, Evaluation.Open)
	testing.expect_value(t, unix(start), unix(now))
	testing.expect(t, os.exists(path), "begin writes the file")
	testing.expect_value(t, memo.text, "1800000000")

	later := time.time_add(now, 3 * DAY)
	start, state = evaluation_begin(path, memo_ledger(&memo), later)
	testing.expect_value(t, state, Evaluation.Open)
	testing.expect_value(t, unix(start), unix(now))
	testing.expect_value(t, days_left(start, later), TRIAL_DAYS - 3)
}

// A stamp in one place is copied as that old time. It is never replaced with now.
@(test)
a_stored_stamp_is_copied_and_not_replaced_with_today :: proc(t: ^testing.T) {
	dir, path := trial_dir(t)
	defer os.remove_all(dir)

	now := time.unix(1_800_000_000, 0)
	testing.expect(t, os.make_directory_all(filepath.dir(path)) == nil)
	old: i64 = 1_799_000_000
	testing.expect(t, os.write_entire_file(path, fmt.tprintf("%d\n", old)) == nil)

	memo: Memo
	start, state := evaluation_read(path, memo_ledger(&memo), now)
	testing.expect_value(t, state, Evaluation.Open)
	testing.expect_value(t, unix(start), old)
	testing.expect_value(t, memo.text, "1799000000")

	testing.expect(t, os.remove(path) == nil)
	start, state = evaluation_read(path, memo_ledger(&memo), now)
	testing.expect_value(t, unix(start), old)
	data, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, strings.trim_space(string(data)), "1799000000")
}

// Garbled, clock-ahead and expired stamps stay over. Begin does not mint today.
@(test)
a_doubtful_or_expired_stamp_is_not_restarted :: proc(t: ^testing.T) {
	dir, path := trial_dir(t)
	defer os.remove_all(dir)

	now := time.unix(1_800_000_000, 0)
	testing.expect(t, os.make_directory_all(filepath.dir(path)) == nil)

	testing.expect(t, os.write_entire_file(path, "x\n") == nil)
	memo: Memo
	_, state := evaluation_read(path, memo_ledger(&memo), now)
	testing.expect_value(t, state, Evaluation.Over)
	testing.expect(t, !memo.found, "a sole garbled stamp is not repaired into today")
	data, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(data), "x\n")
	_, state = evaluation_begin(path, memo_ledger(&memo), now)
	testing.expect_value(t, state, Evaluation.Over)
	data, _ = os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(data), "x\n")

	ahead := unix(time.time_add(now, 365 * DAY))
	testing.expect(t, os.write_entire_file(path, fmt.tprintf("%d\n", ahead)) == nil)
	_, state = evaluation_read(path, {}, now)
	testing.expect_value(t, state, Evaluation.Over)
	_, state = evaluation_begin(path, {}, now)
	testing.expect_value(t, state, Evaluation.Over)
	data, _ = os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, strings.trim_space(string(data)), fmt.tprintf("%d", ahead))

	expired := unix(time.time_add(now, -40 * DAY))
	testing.expect(t, os.write_entire_file(path, fmt.tprintf("%d\n", expired)) == nil)
	aged, aged_state := evaluation_read(path, {}, now)
	testing.expect_value(t, aged_state, Evaluation.Over)
	testing.expect_value(t, unix(aged), expired)
	aged, aged_state = evaluation_begin(path, {}, now)
	testing.expect_value(t, aged_state, Evaluation.Over)
	testing.expect_value(t, unix(aged), expired)
}

// A clock turned back past a stamp already seen ends the evaluation.
@(test)
a_rolled_back_clock_stays_over_on_read :: proc(t: ^testing.T) {
	dir, path := trial_dir(t)
	defer os.remove_all(dir)

	memo: Memo
	now := time.unix(1_800_000_000, 0)
	start, state := evaluation_begin(path, memo_ledger(&memo), now)
	testing.expect_value(t, state, Evaluation.Open)
	back := time.time_add(now, -2 * DAY)
	start, state = evaluation_read(path, memo_ledger(&memo), back)
	testing.expect_value(t, state, Evaluation.Over)
	testing.expect_value(t, start, TRIAL_OVER)
	_, state = evaluation_begin(path, memo_ledger(&memo), back)
	testing.expect_value(t, state, Evaluation.Over)
}
