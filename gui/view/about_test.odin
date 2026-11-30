package leita_view

//review:ignore history-coupled-file about.odin changes with the Updates dialog; this commit only follows the licence wording in the About free line

import "core:fmt"
import "core:strings"
import "core:testing"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/primer"
import "jm:ui/render"

import "../../version"
import "../command"
import "../msg"
import "../notices"
import "../query"

@(private = "file")
about_frame :: proc(gtx: ^ui.Ctx, user: rawptr) {
	m := (^Model)(user)
	scheme := primer.theme_scheme(.Light)
	primer.use(&scheme, .Light)
	defer primer.use(nil) // scheme is this frame's own
	primer.use_fonts(FONTS)
	if ui.row(gtx, gap = 8) {
		settings_menu(gtx, m, nil)
	}
	about_dialog(gtx, m)
	updates_dialog(gtx, m)
	notices_dialog(gtx, m)
}

// About in the settings menu opens About, which names the product, its version,
// its maker and the year of the build, and links to its page; Close closes it.
@(test)
about_names_the_product_and_its_maker :: proc(t: ^testing.T) {
	m: Model
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, about_frame, &m, {900, 700}, fonts)
	defer render.headless_destroy(&h)

	copyright := fmt.tprintf("© %d %s", version.YEAR, BUSINESS)
	testing.expect(t, !ui.probe_tagged(&h.p, copyright), "closed to begin with")
	testing.expect(t, choose(&h.p, &m, "About Leita"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, m.about_open)
	testing.expect(t, !ui.probe_tagged(&h.p, "Check now"), "updates have their own settings entry")
	testing.expect(t, ui.probe_tagged(&h.p, copyright), "the maker and the year")
	testing.expect(t, ui.probe_tagged(&h.p, "mordaunt.dev/leita"), "the product's page")
	testing.expect(t, ui.probe_click_top(&h.p, "Close"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, !m.about_open, "Close closed it")
}

// Close sits in the footer below the maker's line, as in every other dialog,
// so a narrow window's full-screen About keeps it at the window's foot.
@(test)
about_close_sits_in_the_footer :: proc(t: ^testing.T) {
	for size in ([]ops.Size{{900, 700}, {360, 640}}) {
		m: Model
		defer model_destroy(&m)
		fonts := []ops.Font_Ref {
			{0, ui.default_font(), 400},
			{1, ui.default_font(), 500},
			{2, ui.default_font(), 600},
			{3, ui.default_font(), 400},
		}
		h: render.Headless
		render.headless_init(&h, about_frame, &m, size, fonts)
		defer render.headless_destroy(&h)
		testing.expect(t, choose(&h.p, &m, "About Leita"))
		ui.probe_advance(&h.p, 10, 1.0 / 60)
		copyright := ui.probe_bounds(&h.p, fmt.tprintf("© %d %s", version.YEAR, BUSINESS))
		hit, found := ui.probe_find_top(&h.p, "Close")
		if !testing.expect(t, found) {continue}
		close := ops.transform_rect(hit.transform, ops.shape_bounds(&h.p.scene, hit.shape))
		testing.expect(t, copyright.w > 0 && close.y >= copyright.y + copyright.h, "below the maker's line")
		testing.expect(t, close.x + close.w <= size.x && close.y + close.h <= size.y)
		if size.x < 768 {
			testing.expect(t, size.y - (close.y + close.h) < 32, "at the foot of a full-screen About")
		}
		testing.expect(t, ui.probe_click_top(&h.p, "Close"))
		ui.probe_advance(&h.p, 10, 1.0 / 60)
		testing.expect(t, !m.about_open)
		testing.expect_value(t, ui.probe_focus_name(&h.p), "Menu")
	}
}

// About's licences link opens, in its place, every component's notice from the
// copies in the binary; Close closes it.
@(test)
about_opens_the_licences_of_what_leita_is_built_on :: proc(t: ^testing.T) {
	m: Model
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, about_frame, &m, {900, 700}, fonts)
	defer render.headless_destroy(&h)

	testing.expect(t, choose(&h.p, &m, "About Leita"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_click_top(&h.p, "Open-source licences"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, !m.about_open, "the licences took About's place")
	testing.expect(t, m.notices_open)
	for n in notices.ALL {
		testing.expectf(t, ui.probe_tagged(&h.p, n.name), "%s is listed", n.name)
		testing.expectf(t, len(n.text) > 0, "%s has its notice", n.name)
	}
	// WINDOWS is in the binary on every OS so THIRD_PARTY.md can name it.
	// The dialog shows it only where this build links those libraries.
	// "zlib" also occurs in kb_text_shape's notice, so the url is the mark.
	when ODIN_OS == .Windows {
		testing.expect(t, ui.probe_tagged(&h.p, "Mbed TLS"))
		testing.expect(t, ui.probe_tagged(&h.p, "https://zlib.net"))
	} else {
		testing.expect(t, !ui.probe_tagged(&h.p, "Mbed TLS"), "Mbed TLS stays off this build")
		testing.expect(t, !ui.probe_tagged(&h.p, "https://zlib.net"), "zlib stays off this build")
	}
	testing.expect(t, ui.probe_tagged(&h.p, reflow(notices.ALL[0].text, context.temp_allocator)), "a notice is shown whole")
	testing.expect(t, ui.probe_click_top(&h.p, "Close"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, !m.notices_open, "Close closed it")
}

// Updates checks only when asked: opening it sends nothing; Check now
// sends Check_Update; and what the host found is shown, with Update
// where this copy can be replaced in place and Download, the release page,
// where it cannot.
@(test)
updates_checks_for_updates_on_request_and_shows_the_result :: proc(t: ^testing.T) {
	m: Model
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, about_frame, &m, {900, 700}, fonts)
	defer render.headless_destroy(&h)

	PAGE :: "https://example.test/releases/latest"
	testing.expect(t, choose(&h.p, &m, "Updates"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Check now"), "the button is there")
	auto := ui.probe_bounds(&h.p, "Check automatically")
	check := ui.probe_bounds(&h.p, "Check now")
	testing.expect(t, auto.y < check.y + check.h && check.y < auto.y + auto.h, "the switch label and Check now share a row")
	testing.expect(t, sent(&h.p, command.Check_Update) == nil, "opening Updates checks nothing")
	testing.expect(
		t,
		!ui.probe_tagged(&h.p, "This is the latest version of Leita."),
		"and says nothing of a check",
	)
	privacy := "Checks stay off until you turn them on. A check asks the update server for the public release only. Nothing about you or your disks is sent, and Leita never installs a release by itself. One check when Leita opens, and one a day while it stays open."
	testing.expect(t, !ui.probe_tagged(&h.p, privacy), "the privacy prose is not in the body")
	info, _ := ui.probe_center(&h.p, "About update checks")
	ui.probe_move(&h.p, info.x, info.y)
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, privacy), "the info icon's tooltip says it")
	ui.probe_move(&h.p, 0, 0)
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(&h.p, "Check for updates automatically"),
		"automatic checks are offered, off until chosen",
	)
	testing.expect(t, sent(&h.p, command.Automatic_Checks) == nil, "opening Updates does not opt in")
	testing.expect(t, ui.probe_click_top(&h.p, "Check for updates automatically"))
	if got, ok := sent(&h.p, command.Automatic_Checks).?;
	   testing.expect(t, ok, "the switch opts in") {
		testing.expect(t, got.on)
	}

	testing.expect(t, ui.probe_click_top(&h.p, "Check now"))
	testing.expect(t, sent(&h.p, command.Check_Update) != nil, "the click asks the host to check")
	if auto, ok := sent(&h.p, command.Automatic_Checks).?; ok {
		testing.expect(t, !auto.on, "the manual check does not turn automatic checks on")
	}

	// A check under way cannot be started again.
	ui.probe_deliver(&h.p, query.Update{}, query.Update_Result{state = .Checking, page = PAGE})
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Checking for updates…"))

	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result{state = .Current, latest = "v1.0.0", page = PAGE},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(&h.p, "This is the latest version of Leita."),
		"current is said",
	)
	testing.expect(t, !ui.probe_tagged(&h.p, "Update"), "and offers no update")

	// Newer, and this copy can be replaced: Update runs the update.
	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result{state = .Available, latest = "v9.9.9", can_apply = true, page = PAGE},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(&h.p, "Version 9.9.9 of Leita is available."),
		"the newer version is named",
	)
	testing.expect(t, !ui.probe_tagged(&h.p, "Download the update"))
	testing.expect(t, ui.probe_click_top(&h.p, "Update"))
	testing.expect(
		t,
		sent(&h.p, command.Apply_Update) != nil,
		"Update asks the host to replace this copy",
	)

	// Newer, and this copy is not Leita's to replace: Download opens the page.
	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result{state = .Available, latest = "v9.9.9", page = PAGE},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Version 9.9.9 of Leita is available."))
	testing.expect(
		t,
		!ui.probe_tagged(&h.p, "Update"),
		"no Update button for a copy that cannot be replaced",
	)
	testing.expect_value(t, ui.probe_opened_url(&h.p), "")
	testing.expect(t, ui.probe_click_top(&h.p, "Download the update"))
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_opened_url(&h.p), PAGE)

	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result{state = .Applied, latest = "v9.9.9", page = PAGE},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Updated. Restart Leita to use the new version."))

	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result{state = .Failed, problem = .No_Library, page = PAGE},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(
			&h.p,
			"Leita needs libcurl to check for updates, and this system has none. Install the curl package, or download the update from the release page.",
		),
	)

	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result {
			state = .Failed,
			problem = .Other,
			detail = "cannot move the file aside",
			page = PAGE,
		},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(&h.p, "The update failed: cannot move the file aside"),
		"an error the window has no words for is said as it was",
	)
}

@(private = "file")
checks_box_line :: proc(p: ^ui.Probe) -> string {
	said := ui.probe_semantics(p, context.temp_allocator)
	mark := `switch "Check for updates automatically"`
	at := strings.index(said, mark)
	if at < 0 {
		return ""
	}
	rest := said[at:]
	if nl := strings.index(rest, "\n"); nl >= 0 {
		return rest[:nl]
	}
	return rest
}

// The switch shows the click at once. A host answer that could not save
// the choice clears that, leaves the box off, and says checks are off for
// this session. It does not say the click was kept.
@(test)
a_failed_update_choice_clears_the_optimistic_checkbox :: proc(t: ^testing.T) {
	m: Model
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, about_frame, &m, {900, 700}, fonts)
	defer render.headless_destroy(&h)

	warning := fmt.tprintf(
		"Automatic checks are off for this session. The choice could not be saved. The saved choice applies the next time %s opens.",
		version.PRODUCT,
	)
	testing.expect(t, choose(&h.p, &m, "Updates"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, !ui.probe_tagged(&h.p, warning), "a saved session shows no warning")
	testing.expect(t, !strings.contains(checks_box_line(&h.p), " checked"), "the box starts off")

	testing.expect(t, ui.probe_click_top(&h.p, "Check for updates automatically"))
	if got, ok := sent(&h.p, command.Automatic_Checks).?;
	   testing.expect(t, ok, "the click asks to opt in") {
		testing.expect(t, got.on)
	}
	want, optimistic := m.checks_want.?
	testing.expect(t, optimistic && want, "the box is optimistic on until the host answers")
	testing.expect(t, strings.contains(checks_box_line(&h.p), " checked"), "the click shows on")

	ui.probe_deliver(
		&h.p,
		query.Settings{},
		query.Settings_Result{automatic_checks = false, automatic_checks_unsaved = true},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	_, still := m.checks_want.?
	testing.expect(t, !still, "the failed answer drops the optimistic box")
	testing.expect(t, !strings.contains(checks_box_line(&h.p), " checked"), "the box resolves off")
	testing.expect(
		t,
		ui.probe_tagged(&h.p, warning),
		"the warning says checks are off this session",
	)
}

// About names the free boundary: once the Pro evaluation has ended, scanning
// and a current-scan export stay free; while it runs, the line says so.
@(test)
about_says_disk_work_stays_free :: proc(t: ^testing.T) {
	m: Model
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, about_frame, &m, {900, 700}, fonts)
	defer render.headless_destroy(&h)

	testing.expect(t, choose(&h.p, &m, "About Leita"))
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = false, trial_begun = true})
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(&h.p, "Free to scan, chart, search, clean up and export a CSV or JSON of this scan."),
		"after the evaluation, disk work stays free",
	)
	testing.expect(
		t,
		!ui.probe_tagged(&h.p, "Pro trial"),
		"and the evaluation is not still running",
	)

	ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = true, trial_left = 12})
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(
			&h.p,
			"Free to scan, chart, search, clean up and export a CSV or JSON of this scan. Pro trial: 12 days left.",
		),
		"the evaluation is named on the same line",
	)
	testing.expect(
		t,
		!ui.probe_tagged(&h.p, "Free to scan, chart, search, clean up and export a CSV or JSON of this scan."),
		"the ended line is replaced while the evaluation runs",
	)
}

@(private = "file")
notice_frame :: proc(gtx: ^ui.Ctx, user: rawptr) {
	scheme := primer.theme_scheme(.Light)
	primer.use(&scheme, .Light)
	defer primer.use(nil)
	primer.use_fonts(FONTS)
	update_notice(gtx)
	_ = user
}

// A release outside the paid-through date is explained and downloaded, not
// installed. Dismissing the banner names that version.
@(test)
a_release_after_paid_through_is_explained_and_not_installed :: proc(t: ^testing.T) {
	m: Model
	defer model_destroy(&m)
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	h: render.Headless
	render.headless_init(&h, notice_frame, &m, {900, 700}, fonts)
	defer render.headless_destroy(&h)

	PAGE :: "https://example.test/releases/latest"
	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result {
			state = .Available,
			latest = "v9",
			can_apply = true,
			page = PAGE,
			notice = true,
			coverage = .Later,
			paid_through = "2026-10-19T00:00:00Z",
			released = "2026-10-19T00:00:01Z",
		},
	)
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Version 9 of Leita is available."))
	testing.expect(
		t,
		ui.probe_tagged(
			&h.p,
			"Your Leita licence covers releases through 19 Oct 2026. Version 9 was released 19 Oct 2026, which is after that, so it was not installed.",
		),
	)
	testing.expect(t, !ui.probe_tagged(&h.p, "Update"), "the banner does not install it")
	testing.expect_value(t, ui.probe_opened_url(&h.p), "")
	testing.expect(t, ui.probe_click_top(&h.p, "Download the update"))
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_opened_url(&h.p), PAGE)
	testing.expect(t, sent(&h.p, command.Apply_Update) == nil)

	testing.expect(t, ui.probe_click_top(&h.p, "Dismiss banner"))
	if got, ok := sent(&h.p, command.Dismiss_Update).?;
	   testing.expect(t, ok, "dismiss names the version") {
		testing.expect_value(t, command.text_of(&got.version), "v9")
	}
}

// The Updates form is a fixed layout: the switch, Check now and the info icon
// share one 24px height, and a check starting and ending moves none of them,
// nor the dialog's footer under the status line. The button keeps its label
// and width while it checks, and the status line has its row reserved.
@(test)
updates_form_holds_its_layout_while_checking :: proc(t: ^testing.T) {
	m: Model
	defer model_destroy(&m)

	faces := fonts()
	defer delete(faces)

	h: render.Headless
	render.headless_init(&h, about_frame, &m, {900, 700}, faces)
	defer render.headless_destroy(&h)

	testing.expect(t, choose(&h.p, &m, "Updates"))
	ui.probe_advance(&h.p, 60, 1.0 / 60) // the dialog's opening animation done

	box :: proc(h: ^render.Headless, name: string) -> ops.Rect {
		return ui.probe_bounds(&h.p, name)
	}
	idle := [4]ops.Rect{box(&h, "Check now"), box(&h, "Check for updates automatically"), box(&h, "About update checks"), box(&h, "Close")}
	testing.expect_value(t, idle[0].h, 24)
	testing.expect_value(t, idle[1].h, 24)
	testing.expect_value(t, idle[2].h, 24)

	states := [?]query.Update_Result{{state = .Checking}, {state = .Current, latest = "v1.0.0"}, {state = .Idle}}
	for r, i in states {
		ui.probe_deliver(&h.p, query.Update{}, r)
		for frame in 0 ..< 3 {
			ui.probe_advance(&h.p, 4, 1.0 / 60)
			now := [4]ops.Rect{box(&h, "Check now"), box(&h, "Check for updates automatically"), box(&h, "About update checks"), box(&h, "Close")}
			testing.expectf(t, now == idle, "state %d frame %d moved something: %v, was %v", i, frame, now, idle)
		}
	}
	ui.probe_deliver(&h.p, query.Update{}, query.Update_Result{state = .Checking})
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Check now"), "the button keeps its label while it checks")
	testing.expect(t, sent(&h.p, command.Check_Update) == nil)
	_ = ui.probe_click_top(&h.p, "Check now") // the area is live; the button ignores the press
	testing.expect(t, sent(&h.p, command.Check_Update) == nil, "a checking button ignores clicks")
}

// updates_headless is an Updates dialog open on a headless window.
@(private)
updates_headless :: proc(m: ^Model, h: ^render.Headless) {
	model_init(m, "/top")
	m.settings_read = true
	fonts := []ops.Font_Ref {
		{0, ui.default_font(), 400},
		{1, ui.default_font(), 500},
		{2, ui.default_font(), 600},
		{3, ui.default_font(), 400},
	}
	render.headless_init(h, about_frame, m, {900, 700}, fonts)
	m.updates_open = true
	ui.probe_advance(&h.p, 10, 1.0 / 60)
}

// A failed check is a warning with a way to the release page, a release the
// licence's date leaves out leads to Renew with Download demoted, a package
// manager's copy gets no Primary, and an installed update is a success.
@(test)
the_updates_dialog_leads_each_state_to_its_next_step :: proc(t: ^testing.T) {
	PAGE :: "https://example.test/releases/latest"
	m: Model
	h: render.Headless
	updates_headless(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	testing.expect(t, ui.probe_tagged(&h.p, tr_version()), "the installed version is shown")

	ui.probe_deliver(&h.p, query.Update{}, query.Update_Result{state = .Failed, problem = .Unreachable, page = PAGE})
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Leita could not reach the release page. Check the connection."))
	testing.expect(t, ui.probe_click_top(&h.p, "Release page"))
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_opened_url(&h.p), PAGE)

	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result {
			state = .Failed,
			problem = .Ineligible,
			latest = "v9",
			page = PAGE,
			coverage = .Later,
			paid_through = "2026-10-19T00:00:00Z",
			released = "2026-10-20T00:00:00Z",
		},
	)
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(
		t,
		ui.probe_tagged(
			&h.p,
			"Your Leita licence covers releases through 19 Oct 2026. Version 9 was released 20 Oct 2026, which is after that, so it was not installed.",
		),
		"the date is said as the window says dates, in the status slot",
	)
	testing.expect(t, ui.probe_tagged(&h.p, "Download the update"), "Download stays, as a plain button")
	testing.expect(t, ui.probe_click_top(&h.p, "Get updates"))
	ui.probe_advance(&h.p, 2, 1.0 / 60)
	testing.expect_value(t, ui.probe_opened_url(&h.p), UPDATES_URL)

	ui.probe_deliver(
		&h.p,
		query.Update{},
		query.Update_Result{state = .Available, latest = "v9", page = PAGE, guidance = .Package},
	)
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Installed by your package manager. Update it there."))
	testing.expect(t, !ui.probe_tagged(&h.p, "Get updates"))

	ui.probe_deliver(&h.p, query.Update{}, query.Update_Result{state = .Applied, page = PAGE})
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Updated. Restart Leita to use the new version."))
}

// Update is in the footer and holds its label while it installs; Check now
// does not move for it.
@(test)
update_installs_from_the_footer_without_moving_check_now :: proc(t: ^testing.T) {
	m: Model
	h: render.Headless
	updates_headless(&m, &h)
	defer model_destroy(&m)
	defer render.headless_destroy(&h)

	ui.probe_deliver(&h.p, query.Update{}, query.Update_Result{state = .Available, latest = "v9", can_apply = true})
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	before := ui.probe_bounds(&h.p, "Check now")
	update := ui.probe_bounds(&h.p, "Update")
	testing.expect(t, update.y > before.y + before.h, "Update sits in the footer, under the body")
	ui.probe_deliver(&h.p, query.Update{}, query.Update_Result{state = .Applying, latest = "v9", can_apply = true})
	ui.probe_advance(&h.p, 4, 1.0 / 60)
	testing.expect_value(t, ui.probe_bounds(&h.p, "Check now"), before)
	testing.expect_value(t, ui.probe_bounds(&h.p, "Update"), update)
}

@(private = "file")
tr_version :: proc() -> string {
	return msg.trf(current(), .Version, version.VERSION)
}

// The notices reflow: a licence wrapped at 78 columns is joined, and an
// indented line keeps its own.
@(test)
reflow_joins_wrapped_lines_and_keeps_paragraphs_and_indents :: proc(t: ^testing.T) {
	got := reflow("one two\nthree\n\nnext\n  - item\n  - item2\n", context.temp_allocator)
	testing.expect_value(t, got, "one two three\n\nnext\n- item\n- item2")
}

@(test)
about_shows_the_database_and_requests_its_folder :: proc(t: ^testing.T) {
	m := Model{about_open = true}
	defer model_destroy(&m)

	fonts := []ops.Font_Ref{{0, ui.default_font(), 400}, {1, ui.default_font(), 500}, {2, ui.default_font(), 600}, {3, ui.default_font(), 400}}
	h: render.Headless
	render.headless_init(&h, about_frame, &m, {900, 700}, fonts)
	defer render.headless_destroy(&h)

	path := "/custom/place/history.db"
	ui.probe_deliver(&h.p, query.Database{}, query.Database_Result{path = path})
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	testing.expect(t, ui.probe_tagged(&h.p, "Database"))
	testing.expect(t, ui.probe_click_top(&h.p, path))
	found := false
	for c in ui.probe_commands(&h.p) {
		if v, ok := ui.command_as(c, command.Command); ok {
			_, found = v.(command.Locate_Database)
			if found {
				break
			}
		}
	}
	testing.expect(t, found)
}

@(test)
about_cuts_a_long_database_path_and_shows_its_tooltip :: proc(t: ^testing.T) {
	m := Model{about_open = true}
	defer model_destroy(&m)

	fonts := []ops.Font_Ref{{0, ui.default_font(), 400}, {1, ui.default_font(), 500}, {2, ui.default_font(), 600}, {3, ui.default_font(), 400}}
	h: render.Headless
	render.headless_init(&h, about_frame, &m, {360, 640}, fonts)
	defer render.headless_destroy(&h)

	path := "/a/very/long/directory/with/many/components/for/a/custom/location/of/the/leita/history.db"
	ui.probe_deliver(&h.p, query.Database{}, query.Database_Result{path = path})
	ui.probe_advance(&h.p, 10, 1.0 / 60)
	label := ""
	for name in ui.probe_names(&h.p) {
		if strings.contains(name, "…") && strings.contains(name, "history.db") {
			label = name
			break
		}
	}
	if testing.expect(t, label != "", "the path is shortened") {
		bounds := ui.probe_bounds(&h.p, label)
		testing.expect(t, bounds.x >= 0 && bounds.x + bounds.w <= 360, "the link fits")
		ui.probe_move(&h.p, bounds.x + bounds.w / 2, bounds.y + bounds.h / 2)
		ui.probe_advance(&h.p, 30, 1.0 / 60)
		found := false
		for node in ui.probe_current(&h.p).nodes {
			if node.semantics.role == .Tooltip && node.semantics.label == path {
				found = true
			}
		}
		testing.expect(t, found, "the tooltip shows the whole path")
	}
}

@(test)
about_with_database_fits_without_scrolling :: proc(t: ^testing.T) {
	for size in ([]ops.Size{{480, 360}, {360, 640}, {900, 700}, {1000, 700}}) {
		m := Model{about_open = true}
		defer model_destroy(&m)

		faces := fonts()
		defer delete(faces)

		h: render.Headless
		render.headless_init(&h, about_frame, &m, size, faces)
		defer render.headless_destroy(&h)

		path := "/db/history.db"
		ui.probe_deliver(&h.p, query.Database{}, query.Database_Result{path = path})
		ui.probe_deliver(&h.p, query.Licence{}, query.Licence_Result{unlocked = true, trial_left = 30})
		ui.probe_advance(&h.p, 20, 1.0 / 60)
		hit, found := ui.probe_find_top(&h.p, path)
		if testing.expectf(t, found, "database link drawn at %v", size) {
			box := ops.transform_rect(hit.transform, ops.shape_bounds(&h.p.scene, hit.shape))
			under, visible := ui.hit_test(ui.probe_current(&h.p), {box.x + box.w / 2, box.y + box.h / 2}, .Press)
			testing.expectf(t, visible && under.area == hit.area, "database link visible at %v: %v", size, box)
		}
		copyright := fmt.tprintf("© %d %s", version.YEAR, BUSINESS)
		before := ui.probe_bounds(&h.p, copyright)
		footer, found_close := ui.probe_find_top(&h.p, "Close")
		if testing.expect(t, found_close) {
			close := ops.transform_rect(footer.transform, ops.shape_bounds(&h.p.scene, footer.shape))
			testing.expectf(t, before.w > 0 && before.y + before.h <= close.y, "copyright above footer at %v: %v %v", size, before, close)
		}
		ui.probe_scroll_at(&h.p, {size.x / 2, size.y / 2}, 300)
		ui.probe_advance(&h.p, 15, 1.0 / 60)
		testing.expectf(t, before == ui.probe_bounds(&h.p, copyright), "About scrolls at %v", size)
	}
}
