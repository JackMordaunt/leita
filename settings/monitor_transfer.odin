package leita_settings

import "jm:sqlite3"

/*
transfer_apply adds rows to the watch list.

A place that is not watched is inserted. A place already watched with the same
frequency and limits is left untouched, including the time it was added. A
place already watched with a different frequency or limits fails the whole
call. Rows the file does not mention stay.

The call does not turn monitoring on, and it does not write webhooks, runs,
alerts, licences or the trial clock. When monitoring is persisted on, or that
flag cannot be read, nothing is inserted. The check and the inserts are one
transaction, so a failure leaves the store as it was.
*/

// Transfer_Status is how a transfer check or apply ended. Failed carries err.
// Ready means the rows may be inserted: monitoring is off and no row collides.
Transfer_Status :: enum u8 {
	Applied,
	Ready,
	Monitoring_On,
	Conflict,
	Duplicate,
	Failed,
}

// Transfer_Report is the outcome of one import. place is the conflicting or
// duplicated path, in the temp allocator, when status is Conflict or Duplicate.
// added is how many rows were inserted. kept is how many already matched.
Transfer_Report :: struct {
	status: Transfer_Status,
	added:  int,
	kept:   int,
	place:  string,
	err:    sqlite3.Error,
}

// transfer_preview checks rows and leaves the store unchanged. Ready means an
// apply of the same rows would insert. Monitoring_On, Conflict and Duplicate
// refuse the whole file. The check is one transaction, then rolled back.
transfer_preview :: proc(st: ^Store, rows: []Watch) -> (report: Transfer_Report) {
	report = transfer_run(st, rows, 0, false)
	return
}

// transfer_apply merges rows into st. now is the added time of a row that was
// not watched yet. rows must already be canonical and within the command's
// bounds; a repeated place in rows is Duplicate. Call preview first when a
// refusal must not be followed by other work: apply checks again, in its own
// transaction, and inserts only when that check is Ready.
transfer_apply :: proc(st: ^Store, rows: []Watch, now: i64) -> (report: Transfer_Report) {
	report = transfer_run(st, rows, now, true)
	return
}

@(private)
transfer_run :: proc(
	st: ^Store,
	rows: []Watch,
	now: i64,
	write: bool,
) -> (
	report: Transfer_Report,
) {
	if err := write_allowed(st); err != nil {
		report.status = .Failed
		report.err = err
		return
	}
	if err := sqlite3.exec(st.db, "BEGIN IMMEDIATE"); err != nil {
		report.status = .Failed
		report.err = err
		return
	}

	// Read the persisted switch inside the transaction. monitoring() treats a
	// failed read as off, which would insert under a scheduler that is on.
	current, read_err := setting_value(st, MONITOR)
	if read_err != nil {
		_ = sqlite3.exec(st.db, "ROLLBACK")
		report.status = .Failed
		report.err = read_err
		return
	}
	if current == ON {
		_ = sqlite3.exec(st.db, "ROLLBACK")
		report.status = .Monitoring_On
		return
	}

	//review:ignore odin-allocator-contract the message is temporary and said at once by the caller, as the cli says every message
	//review:ignore odin-allocator-parameter a one-shot command: its text and rows are temporary and consumed before the next call, as everywhere in the cli
	existing, err := watches(st, context.temp_allocator)
	if err != nil {
		_ = sqlite3.exec(st.db, "ROLLBACK")
		report.status = .Failed
		report.err = err
		return
	}

	for row, i in rows {
		for earlier in rows[:i] {
			if earlier.place == row.place {
				_ = sqlite3.exec(st.db, "ROLLBACK")
				report.status = .Duplicate
				report.place = row.place
				return
			}
		}
	}

	for row in rows {
		for have in existing {
			if have.place != row.place {
				continue
			}
			if have.every != row.every || have.limits != row.limits {
				_ = sqlite3.exec(st.db, "ROLLBACK")
				report.status = .Conflict
				report.place = row.place
				return
			}
		}
	}

	if !write {
		_ = sqlite3.exec(st.db, "ROLLBACK")
		report.status = .Ready
		return
	}

	for row in rows {
		found := false
		for have in existing {
			if have.place == row.place {
				found = true
				break
			}
		}
		if found {
			report.kept += 1
			continue
		}
		fresh := row
		fresh.added = now
		if err = watch(st, fresh); err != nil {
			_ = sqlite3.exec(st.db, "ROLLBACK")
			report.status = .Failed
			report.err = err
			return
		}
		report.added += 1
	}

	if err = sqlite3.exec(st.db, "COMMIT"); err != nil {
		_ = sqlite3.exec(st.db, "ROLLBACK")
		report.status = .Failed
		report.err = err
		report.added = 0
		report.kept = 0
		return
	}
	report.status = .Applied
	return
}
