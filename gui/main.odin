package leita_gui

import "jm:ui/shell"

import "../history"
import "../scan"
import "app"
import "brand"
@(require) import "leaks"
import "msg"
import "query"
import "view"

// run opens the application on path. The executable owns process arguments.
run :: proc(path: string, title_bar := query.Title_Bar_Choice.Unset, allocator := context.allocator) {
	defer free_all(context.temp_allocator)

	// Each finished scan is kept, to compare the next with.
	kept := history.default_path()
	defer delete(kept)

	h := new(app.Host, allocator)
	defer free(h, allocator)

	app.init(h, path, shell.wake, kept, made_up = scan.synthetic_day())
	defer app.stop(h)

	m: view.Model
	view.model_init(&m, path, msg.system_locale())
	defer view.model_destroy(&m)

	// A flag fixes the caption for the session; otherwise the stored setting,
	// or the platform's default, does, so the first frame is already right.
	m.title_bar = title_bar
	m.title_bar_forced = title_bar != .Unset
	if m.title_bar == .Unset {
		m.title_bar = app.settings_answer(&h.desk).title_bar
	}
	m.title_bar_told = m.title_bar

	faces := view.fonts()
	defer delete(faces)

	scripts := view.fallbacks(faces)
	defer delete(scripts)

	shell.run(
		{
			title = view.window_title(path),
			width = 1280,
			height = 820,
			min_width = 640,
			min_height = 420,
			ui = view.view,
			user = &m,
			fonts = faces,
			fallbacks = scripts,
			clear = {255, 255, 255, 255},
			data = app.data_host(h),
			title_bar = view.title_bar_mode(m.title_bar),
			icon_light = brand.png(false),
			icon_dark = brand.png(true),
		},
	)
}
