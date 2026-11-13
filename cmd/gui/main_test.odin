package main

import "core:testing"

import "../../cli"
import "../../gui/query"

// A flag, help and version among them, makes Leita leita; a path, or nothing,
// opens the window. Two paths go to leita, which says what is wrong with them.
@(test)
a_flag_makes_leita_the_command_line :: proc(t: ^testing.T) {
	testing.expect(t, opens({}))
	testing.expect(t, opens({"/tmp"}))
	testing.expect(t, !opens({"-h"}))
	testing.expect(t, !opens({"--version"}))
	testing.expect(t, !opens({"/tmp", "--report", "-", "--format", "json"}))
	testing.expect(t, !opens({"--no-history", "/tmp"}))
	testing.expect(t, !opens({"monitor", "-h"}))
	testing.expect(t, !opens({"journal"}))
	testing.expect(t, !opens({"licence"}))
	testing.expect(t, !opens({"history"}))
	testing.expect(t, !opens({"update"}))
	testing.expect(t, !opens({"a", "b"}))
}

opens :: proc(args: []string) -> bool {
	open, _, _ := cli.window_wanted(args)
	return open
}

// --title-bar picks the caption for the run and still opens the window, with
// or without a path; a missing or unknown value goes to leita, which refuses it.
@(test)
the_title_bar_flag_keeps_the_window :: proc(t: ^testing.T) {
	testing.expect(t, opens({"--title-bar=system"}))
	testing.expect(t, opens({"--title-bar=custom", "/tmp"}))
	testing.expect(t, opens({"/tmp", "--title-bar", "system"}))
	testing.expect(t, !opens({"--title-bar=weird"}))
	testing.expect(t, !opens({"--title-bar"}))
	testing.expect(t, !opens({"--title-bar=system", "--report", "-"}))
	testing.expect(t, !opens({"--title-bar=system", "a", "b"}))

	rest, bar, ok := cli.title_bar_args({"--title-bar=system", "/tmp", "--title-bar", "custom"})
	testing.expect(t, ok)
	testing.expect_value(t, bar, query.Title_Bar_Choice.Custom)
	testing.expect_value(t, len(rest), 1)
	testing.expect_value(t, rest[0], "/tmp")
	_, bar, ok = cli.title_bar_args({"/tmp"})
	testing.expect(t, ok)
	testing.expect_value(t, bar, query.Title_Bar_Choice.Unset)
}

// Finder's -psn_ argument is dropped, so an app opened from it with no
// argument, or with a path dropped on it, opens the window rather than refusing
// a flag; every other argument is kept, in order.
@(test)
a_process_serial_number_is_not_a_flag :: proc(t: ^testing.T) {
	alone := []string{"-psn_0_1234567"}
	testing.expect_value(t, len(without_psn(alone)), 0)
	testing.expect(t, opens(without_psn(alone)))

	dropped := []string{"-psn_0_1234567", "/Volumes/Backup"}
	kept := without_psn(dropped)
	testing.expect_value(t, len(kept), 1)
	testing.expect_value(t, kept[0], "/Volumes/Backup")
	testing.expect(t, opens(kept))

	flags := []string{"/tmp", "--report", "-"}
	testing.expect_value(t, len(without_psn(flags)), 3)
	testing.expect(t, !opens(without_psn(flags)))
}
