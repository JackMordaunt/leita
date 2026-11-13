package main

import "../../appid"
import "../../cli"
import "../../gui"
import "core:debug/trace"
import "core:os"
import "core:strings"
@(require) import "jm:debug"

/*
without_psn drops arguments with the -psn_ prefix so launch does not treat them
as command-line flags. The remaining arguments keep their order in args' storage.
*/
without_psn :: proc(args: []string) -> []string {
	n := 0
	for a in args {
		if !strings.has_prefix(a, "-psn_") {
			args[n] = a
			n += 1
		}
	}
	return args[:n]
}

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	when ODIN_DEBUG {
		da: debug.Allocator
		debug.init(&da, context.allocator)
		defer debug.destroy(&da)
		defer debug.report(&da)
		context.allocator = debug.allocator(&da)
	}
	context.assertion_failure_proc = trace.assertion_failure_proc
	appid.set()
	defer free_all(context.temp_allocator)
	args := without_psn(os.args[1:])
	open, path, bar := cli.window_wanted(args)
	if !open {
		attach_console()
		cli.running_as = .Window
		return cli.run(args)
	}
	gui.run(path, bar)
	return 0
}
