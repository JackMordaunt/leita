package leita_settings

import "core:time"

import "../licence"

/*
TRIAL is when the 30-day Pro evaluation began, in unix seconds. It is
kept here as well as in the first-use file beside this store
(licence.first_use), so that deleting either does not start the trial again.
*/
TRIAL :: "trial"

// trial_ledger keeps the trial's start in st for licence.first_use; nil keeps
// it nowhere.
trial_ledger :: proc(st: ^Store) -> licence.Ledger {
	if st == nil {
		return {}
	}
	return {user = st, get = trial_get, set = trial_set}
}

/*
trial_began is when the trial began, as the first-use file and the store
beside the history store at kept remember it (licence.first_use): for the
command line, which opens the store for this alone. A store that will not open
leaves the file to remember it alone.
*/
trial_began :: proc(kept: string, now: time.Time) -> time.Time {
	if kept == "" {
		return licence.first_use("", {}, now)
	}
	st: Store
	opened := open(&st, licence.path_beside(kept, context.temp_allocator, FILE)) == nil
	defer if opened {
		close(&st)
	}
	return licence.first_use(
		licence.path_beside(kept, context.temp_allocator, licence.FIRST_USE),
		trial_ledger(&st if opened else nil),
		now,
	)
}

/*
trial_read is the evaluation stored beside the history store at kept, at now.
It does not start one. A store that will not open leaves the file to answer
alone. Both places empty is None and writes nothing.
*/
//review:ignore odin-allocator-parameter the paths it builds are temporary, as trial_began builds them; nothing it returns is kept
trial_read :: proc(kept: string, now: time.Time) -> (time.Time, licence.Evaluation) {
	if kept == "" {
		return licence.evaluation_read("", {}, now)
	}
	st: Store
	opened := open(&st, licence.path_beside(kept, context.temp_allocator, FILE)) == nil
	defer if opened {
		close(&st)
	}

	//review:ignore odin-allocator-parameter the stamp's path is temporary, as the settings path above
	stamp := licence.path_beside(kept, context.temp_allocator, licence.FIRST_USE)
	return licence.evaluation_read(stamp, trial_ledger(&st if opened else nil), now)
}

/*
trial_begin starts the evaluation beside kept when none is stored, through
trial_began. An evaluation already open or over is left as trial_read found
it: an expired one is not restarted, and a second begin does not move the start.
*/
trial_begin :: proc(kept: string, now: time.Time) -> (time.Time, licence.Evaluation) {
	start, state := trial_read(kept, now)
	if state != .None {
		return start, state
	}
	began := trial_began(kept, now)
	if began == licence.TRIAL_OVER || licence.days_left(began, now) <= 0 {
		return began, .Over
	}
	return began, .Open
}

@(private = "file")
trial_get :: proc(user: rawptr) -> (string, bool) {
	return get((^Store)(user), TRIAL, context.temp_allocator)
}

@(private = "file")
trial_set :: proc(user: rawptr, text: string) -> bool {
	return set((^Store)(user), TRIAL, text) == nil
}
