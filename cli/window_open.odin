package leita_cli

import "core:os"
import "core:strings"

import "../gui/query"

TITLE_BAR_FLAG :: "--title-bar"

/*
window_wanted says whether args should open the window, and on which folder.
--title-bar=custom|system, or --title-bar custom|system, may stand beside the
path; the last flag wins. A missing or unknown value, a subcommand, or more
than one path does not open the window, so the command line can refuse it.
An absent path is the home directory.
*/
window_wanted :: proc(args: []string, allocator := context.temp_allocator) -> (open: bool, path: string, bar: query.Title_Bar_Choice) {
	rest, choice, ok := title_bar_args(args, allocator)
	bar = choice
	if !ok {
		return false, "", {}
	}
	switch {
	case len(rest) == 0:
		return true, os.user_home_dir(allocator) or_else "/", bar
	case is_subcommand(rest):
		return false, "", bar
	case len(rest) == 1 && !strings.has_prefix(rest[0], "-"):
		return true, rest[0], bar
	}
	return false, "", bar
}

/*
title_bar_args takes the window's caption flag out of args. rest is the other
arguments in order. ok is false when the flag has no value or a value that is
neither custom nor system.
*/
title_bar_args :: proc(args: []string, allocator := context.temp_allocator) -> (rest: []string, bar: query.Title_Bar_Choice, ok: bool) {
	kept := make([dynamic]string, 0, len(args), allocator)
	for i := 0; i < len(args); i += 1 {
		a := args[i]
		word: string
		switch {
		case a == TITLE_BAR_FLAG:
			if i + 1 >= len(args) {
				return args, .Unset, false
			}
			i += 1
			word = args[i]
		case strings.has_prefix(a, TITLE_BAR_FLAG + "="):
			word = a[len(TITLE_BAR_FLAG) + 1:]
		case:
			append(&kept, a)
			continue
		}
		switch word {
		case "custom":
			bar = .Custom
		case "system":
			bar = .System
		case:
			return args, .Unset, false
		}
	}
	return kept[:], bar, true
}
