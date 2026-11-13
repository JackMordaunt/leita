package leita_view

//review:ignore history-coupled-file about_test.odin follows the Updates dialog commit; this one only gives update_notice the banner pager

import "core:fmt"
import "core:strings"

import "jm:ui"
import "jm:ui/design"
import "jm:ui/primer"
import tok "jm:ui/primer/tokens"

import "../../version"
import "../command"
import mark "../mark"
import "../notices"
import "../query"

/*
About: About in the settings menu opens a dialog that says what this is and
whose: the mark and the name, the version, the business that makes it, what
it is for, the licence it runs under as the licence dialog says it, where to
read more, and a link to the licences of what it is built on, which opens a
dialog of every component's notice in its place. Updates has its own settings
entry, with explicit installation and optional startup and daily checks.
*/

// BUSINESS is who makes and sells leita, as LICENSE.md names the Licensor.
BUSINESS :: "Librium LLC"

// HOME_URL is the product's page.
HOME_URL :: "https://mordaunt.dev/leita"

// ABOUT_MARK_SIZE is the mark's size in the About dialog.
ABOUT_MARK_SIZE :: 72

// ABOUT_MARK_COMPACT is the mark's size in a short window.
ABOUT_MARK_COMPACT :: 32


// about_dialog is About, over everything while it is open.
@(private)
about_dialog :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if !m.about_open {
		return
	}
	// Close sits in the footer, as in every other dialog, so a full-screen
	// About keeps it at the window's foot.
	close := false
	footer := [?]primer.Dialog_Button{{content = tr(.Close), clicked = &close}}
	defer if close {m.about_open = false}

	if primer.dialog(
		gtx,
		&m.about_open,
		trf(gtx, .About, version.PRODUCT),
		footer = footer[:],
		width = .Medium,
		narrow = .Fullscreen,
	) {
		// A short window drops the mark to a small one and puts the two links in a
		// row, so that the dialog fits it without scrolling.
		short := compact(gtx)
		ui.column(gtx, gap = 0 if short else 8, align = .Fill)
		if ui.row(gtx, gap = 16, align = .Center) {
			about_mark(gtx, ABOUT_MARK_COMPACT if short else ABOUT_MARK_SIZE)
			if ui.column(gtx, gap = 2) {
				title(gtx, version.PRODUCT)
				primer.text(
					gtx,
					trf(gtx, .Version, version.VERSION),
					.Small,
					color = primer.color(.Fg_Color_Muted),
				)
			}
		}
		primer.text(gtx, tr(.Tagline), weight = .Semibold)
		primer.text(gtx, tr(.Explainer))
		if line := licence_line(gtx); line != "" {
			primer.text(gtx, line, .Small, color = primer.color(.Fg_Color_Muted))
		}
		db, _ := ui.need(gtx, query.Database{}, query.Database_Result)
		if db != nil && db.path != "" {
			name := tr(.Database)
			style := primer.text_style(.Small)
			name_width := design.layout_style(gtx, name, style, primer.font_for(gtx, style.weight)).width
			shown := safe(gtx, db.path)
			label := cut_path(gtx, shown, max(gtx.constraints.max.x - name_width - 8, 0))
			if ui.row(gtx, gap = 8, align = .Center) {
				primer.text(gtx, name, .Small, color = primer.color(.Fg_Color_Muted))
				if ui.stack(gtx) {
					if primer.link(gtx, label) {
						ui.command(gtx, command.Command(command.Locate_Database{}))
					}
					if label != shown {
						primer.tooltip(gtx, raw_tip_text(gtx, db.path), ui.last_widget(gtx))
					}
				}
			}
		}
		rights := fmt.aprintf("© %d %s", version.YEAR, BUSINESS, allocator = gtx.allocator)
		if ui.wrap(gtx, gap = 16, line_gap = 4, align = .Center) {
			if primer.link(gtx, "mordaunt.dev/leita") {
				ui.open_url(gtx, HOME_URL)
			}
			if primer.link(gtx, tr(.Notices)) {
				m.about_open = false
				m.notices_open = true
			}
			if short {
				primer.text(gtx, rights, .Small, color = primer.color(.Fg_Color_Muted))
			}
		}
		if !short {
			primer.text(gtx, rights, .Small, color = primer.color(.Fg_Color_Muted))
		}
	}
}

// updates_dialog keeps update preferences and explicit actions together. The
// footer holds the action a found release offers, Update or Download or Renew,
// beside Close; the body says where the check stands.
@(private)
updates_dialog :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if !m.updates_open {
		return
	}
	r, _ := ui.need(gtx, query.Update{}, query.Update_Result)
	plan := update_plan(r)
	state := r.state if r != nil else query.Update_State.Idle
	close, apply, download, renew := false, false, false, false
	buttons: [3]primer.Dialog_Button
	n := 0
	buttons[n] = {content = tr(.Close), clicked = &close}
	n += 1
	if plan.secondary == .Download {
		buttons[n] = {content = tr(.Download_Update), trailing = .Link_External, clicked = &download}
		n += 1
	}
	switch plan.primary {
	case .None:
	case .Apply:
		// Busy holds the label and width: the spinner takes the button while it installs.
		buttons[n] = {
			content  = tr(.Update_Now),
			type     = .Primary,
			loading  = state == .Applying,
			disabled = state == .Checking,
			clicked  = &apply,
		}
		n += 1
	case .Download:
		buttons[n] = {content = tr(.Download_Update), type = .Primary, trailing = .Link_External, clicked = &download}
		n += 1
	case .Renew:
		buttons[n] = {content = tr(.Renew_Licence), type = .Primary, trailing = .Link_External, clicked = &renew}
		n += 1
	}
	// The version follows the title in the header, as the trial's countdown does in
	// the Licence dialog, so the body is the check and what it found.
	if primer.dialog(
		gtx,
		&m.updates_open,
		tr(.Updates),
		subtitle = trf(gtx, .Version, version.VERSION),
		footer = buttons[:n],
		subtitle_inline = true,
		width = .Large,
		align = .Top,
		narrow = .Fullscreen,
	) {
		ui.column(gtx, gap = gap_in(gtx, 12), align = .Start)
		update_check(gtx, m, r)
	}
	if close {
		m.updates_open = false
	}
	if apply {
		ui.command(gtx, command.Command(command.Apply_Update{}))
	}
	if download && r != nil && r.page != "" {
		ui.open_url(gtx, r.page)
	}
	if renew {
		ui.open_url(gtx, m.buy_url if m.buy_url != "" else UPDATES_URL)
	}
}

// Update_Action is what the footer offers for a release.
Update_Action :: enum u8 {
	None,
	Apply,
	Download,
	Renew,
}

// Update_Plan is the footer's primary action for a release, and a plain
// Download beside it when the primary is something else.
Update_Plan :: struct {
	primary, secondary: Update_Action,
}

/*
update_plan chooses the footer's actions. A release this copy may take is
Update. One outside the paid-through date is Renew licence, with Download
beside it: a build Pro does not cover is not the one to push. One that a
package manager owns is a plain Download only, since the person updates it
there.
*/
@(private)
update_plan :: proc(r: ^query.Update_Result) -> (p: Update_Plan) {
	// The button stays while it installs, spinning, so the footer does not shift.
	if r != nil && r.state == .Applying {
		p.primary = .Apply
		return
	}
	if !update_offer(r) {
		return
	}
	switch {
	case r.can_apply && r.coverage != .Later && r.coverage != .Unstamped:
		p.primary = .Apply
	case r.coverage == .Later:
		p.primary, p.secondary = .Renew, .Download
	case r.guidance == .Package || r.guidance == .Scoop:
		p.secondary = .Download
	case:
		p.primary = .Download
	}
	return
}

// update_offer is whether a release is on offer: found, or found and refused
// for the licence's date.
@(private)
update_offer :: proc(r: ^query.Update_Result) -> bool {
	return r != nil && (r.state == .Available || (r.state == .Failed && r.problem == .Ineligible))
}

// release_version is a release's version as a person reads it: the tag's
// leading v dropped, since the message already says Version.
@(private)
release_version :: proc(tag: string) -> string {
	if len(tag) > 1 && (tag[0] == 'v' || tag[0] == 'V') && tag[1] >= '0' && tag[1] <= '9' {
		return tag[1:]
	}
	return tag
}

/*
automatic_checks is whether automatic update checks are on, as the host
last said, and its settings. The switch is optimistic, so a click shows at
once (checks_want) until the host answers. A failed write is off for this
session, so the switch follows that instead of the click; a saved answer
drops the click once the host agrees. The Updates dialog and the settings
menu share it.
*/
@(private)
automatic_checks :: proc(gtx: ^ui.Ctx, m: ^Model) -> (on: bool, s: ^query.Settings_Result) {
	s, _ = ui.need(gtx, query.Settings{}, query.Settings_Result)
	if s != nil {
		if s.automatic_checks_unsaved {
			m.checks_want = nil
		} else if want, chosen := m.checks_want.?; chosen && want == s.automatic_checks {
			m.checks_want = nil
		}
	}
	return m.checks_want.? or_else (s != nil && s.automatic_checks), s
}

// set_automatic_checks shows the choice at once and asks the host to keep it.
@(private)
set_automatic_checks :: proc(gtx: ^ui.Ctx, m: ^Model, on: bool) {
	m.checks_want = on
	ui.command(gtx, command.Command(command.Automatic_Checks{on = on}))
}

/*
update_check is the Check now button and what the host found. The button
sends command.Check_Update. The footer carries the action (update_plan). The
switch is the opt-in, off until the person turns it on. The status keeps its
row whether or not it has words, so a check starting and ending moves
nothing under it.
*/
@(private)
update_check :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Update_Result) {
	on, s := automatic_checks(gtx, m)
	state := r.state if r != nil else query.Update_State.Idle
	offer := update_offer(r)
	muted := primer.color(.Fg_Color_Muted)
	// The row wraps in a narrow window rather than clip Check now.
	if ui.wrap(gtx, gap = 8, line_gap = 8, align = .Center) {
		primer.text(gtx, tr(.Automatic_Checks_Label))
		// Small and unlabelled, as the settings menu's: the words beside it say what it is.
		if primer.toggle_switch(gtx, &on, tr(.Automatic_Checks), size = .Small, label_on = "", label_off = "") {
			set_automatic_checks(gtx, m, on)
		}
		// 24px like the switch beside it. The sync icon is the visual a spinner
		// takes over while a check runs, so the label and the width hold.
		if primer.button(
			gtx,
			tr(.Check_Updates),
			size = .XSmall,
			leading = .Sync,
			loading = state == .Checking,
			inactive = state == .Applying,
		) {
			ui.command(gtx, command.Command(command.Check_Update{}))
		}
		// What a check sends and when it runs is prose, kept in a tooltip.
		primer.icon_button(
			gtx,
			.Info,
			tr(.Update_Checks_About),
			.Invisible,
			.XSmall,
			description = strings.concatenate(
				{trf(gtx, .Update_Privacy, version.PRODUCT), " ", trf(gtx, .Automatic_Checks_Caption, version.PRODUCT)},
				gtx.allocator,
			),
			tooltip_direction = .S,
		)
	}
	ineligible := state == .Failed && r.problem == .Ineligible
	// The link to the release follows the status on its line, and wraps under it
	// when the status is long.
	if ui.wrap(gtx, gap = 12, line_gap = 4, align = .Center) {
		if primer.slot(gtx, 1, .Small) {
			update_status(gtx, r, ineligible)
		}
		if state == .Failed && !ineligible && r.page != "" && primer.link(gtx, tr(.Release_Page)) {
			ui.open_url(gtx, r.page)
		}
		if (offer || state == .Applying) && r.latest != "" && primer.link(gtx, tr(.Update_Notes)) {
			ui.open_url(gtx, r.page)
		}
	}
	if !ineligible {
		coverage_message(gtx, r)
	}
	if line := guidance_line(gtx, r); line != "" && offer {
		primer.text(gtx, line, .Small, color = muted)
	}
	// The saved choice is unchanged. This does not say the click took effect.
	if s != nil && s.automatic_checks_unsaved {
		primer.inline_message(gtx, trf(gtx, .Automatic_Checks_Unsaved, version.PRODUCT), .Warning, .Small)
	}
}

// update_status is the check's outcome in the status slot: a failure as a
// warning (the release page link follows the slot), an installed update as a success,
// a release refused for the licence's date as its coverage warning, and
// anything else as plain text.
@(private)
update_status :: proc(gtx: ^ui.Ctx, r: ^query.Update_Result, ineligible: bool) {
	if r == nil {
		return
	}
	switch {
	case ineligible:
		coverage_message(gtx, r)
	case r.state == .Failed:
		primer.inline_message(gtx, update_line(gtx, r), .Warning, .Small)
	case r.state == .Applied:
		// The host has no restart command to offer, so the message says how to take it.
		primer.inline_message(gtx, update_line(gtx, r), .Success, .Small)
	case:
		if line := update_line(gtx, r); line != "" {
			color := primer.color(.Fg_Color_Default if r.state == .Available else .Fg_Color_Muted)
			primer.text(gtx, line, .Small, color = color)
		}
	}
}

// coverage_message is coverage_line as a warning when the date leaves this
// release out of the licence, and as muted text when it covers it.
@(private)
coverage_message :: proc(gtx: ^ui.Ctx, r: ^query.Update_Result) {
	line := coverage_line(gtx, r)
	if line == "" {
		return
	}
	if r.coverage == .Later || r.coverage == .Unstamped {
		primer.inline_message(gtx, line, .Warning, .Small)
		return
	}
	primer.text(gtx, line, .Small, color = primer.color(.Fg_Color_Muted))
}

// update_notice is the quiet banner for a release the person has not
// dismissed. Download and Update are explicit. Dismiss hides this version.
@(private)
update_notice :: proc(gtx: ^ui.Ctx, pg: ^Banner_Pager = nil) {
	r, _ := ui.need(gtx, query.Update{}, query.Update_Result)
	if r == nil || !r.notice || r.latest == "" {
		return
	}
	desc := coverage_line(gtx, r)
	if desc == "" {
		desc = guidance_line(gtx, r)
	}
	may_apply := r.can_apply && r.coverage != .Later && r.coverage != .Unstamped
	primary := tr(.Update_Now) if may_apply else tr(.Download_Update)
	args := pager_args(gtx, pg)
	switch primer.banner(
		gtx,
		trf(gtx, .Update_Available, version.PRODUCT, release_version(r.latest)),
		desc,
		.Info,
		primary = primary,
		secondary = tr(.Update_Notes),
		dismissible = true,
		trailing = args.draw,
		trailing_user = args.user,
		trailing_width = args.width,
	) {
	case .None:
	case .Primary:
		if may_apply {
			ui.command(gtx, command.Command(command.Apply_Update{}))
		} else if r.page != "" {
			ui.open_url(gtx, r.page)
		}
	case .Secondary:
		if r.page != "" {
			ui.open_url(gtx, r.page)
		}
	case .Dismiss:
		ui.command(
			gtx,
			command.Command(command.Dismiss_Update{version = command.text_make(r.latest)}),
		)
	}
}

// update_line says where the check stands, "" until one is asked for.
@(private)
update_line :: proc(gtx: ^ui.Ctx, r: ^query.Update_Result) -> string {
	if r == nil {
		return ""
	}
	switch r.state {
	case .Idle:
		return ""
	case .Checking:
		return tr(.Checking_Updates)
	case .Current:
		return trf(gtx, .Update_Current, version.PRODUCT)
	case .Available:
		if r.latest == "" {
			return trf(gtx, .Update_Available_Unknown, version.PRODUCT)
		}
		return trf(gtx, .Update_Available, version.PRODUCT, release_version(r.latest))
	case .Applying:
		return tr(.Updating)
	case .Applied:
		return trf(gtx, .Update_Applied, version.PRODUCT)
	case .Failed:
		switch r.problem {
		case .No_Library:
			return trf(gtx, .Update_No_Curl, version.PRODUCT)
		case .Unreachable:
			return trf(gtx, .Update_Unreachable, version.PRODUCT)
		case .Not_Published:
			return trf(gtx, .Update_Not_Published, version.PRODUCT)
		case .Ineligible:
			return ""
		case .None, .Other:
			return trf(gtx, .Update_Failed, r.detail)
		}
	}
	return ""
}

// coverage_line says whether a retained Pro installation may take the
// candidate. None says nothing: the date does not apply.
@(private)
coverage_line :: proc(gtx: ^ui.Ctx, r: ^query.Update_Result) -> string {
	if r == nil {
		return ""
	}
	switch r.coverage {
	case .None:
		return ""
	case .Covered:
		return trf(gtx, .Update_Covered, date_of(gtx, r.paid_through))
	case .Later:
		return trf(
				gtx,
				.Update_Later,
				version.PRODUCT,
				date_of(gtx, r.paid_through),
				release_version(r.latest),
				date_of(gtx, r.released),
			)
	case .Unstamped:
		return trf(gtx, .Update_Unstamped, version.PRODUCT, date_of(gtx, r.paid_through))
	}
	return ""
}

// guidance_line says which installer owns this copy, when one does.
@(private)
guidance_line :: proc(gtx: ^ui.Ctx, r: ^query.Update_Result) -> string {
	if r == nil {
		return ""
	}
	switch r.guidance {
	case .None:
		return ""
	case .Package:
		return tr(.Update_Package)
	case .Scoop:
		return tr(.Update_Scoop)
	case .App_Image:
		return tr(.Update_App_Image)
	case .Installer:
		return tr(.Update_Installer)
	case .Bundle:
		return tr(.Update_Bundle)
	case .Journal:
		return tr(.Update_Journal)
	case .Link:
		return tr(.Update_Link)
	case .Dev:
		return tr(.Update_Dev)
	}
	return ""
}

// NOTICES_HEIGHT is how tall the components' list is at most while the dialog
// floats, and NOTICES_FLOOR the least it is kept to in a short window.
NOTICES_HEIGHT :: f32(440)
NOTICES_FLOOR :: f32(96)

// notices_dialog is the licences of what leita is built on: each component's
// name, licence and page, and its notice as its licence words it, the window's
// own copy of gui/notices.
@(private)
notices_dialog :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if !m.notices_open {
		return
	}
	close := false
	buttons := [1]primer.Dialog_Button{{content = tr(.Close), clicked = &close}}
	if primer.dialog(
		gtx,
		&m.notices_open,
		tr(.Notices),
		footer = buttons[:],
		width = .XLarge,
		narrow = .Fullscreen,
	) {
		// The intro stays put and the components scroll below it, in a list the
		// window's height caps: nothing static sits in a scroll box.
		ui.column(gtx, gap = gap_in(gtx, 12), align = .Fill)
		primer.text(gtx, trf(gtx, .Notices_Intro, version.PRODUCT))
		room := pinned_room(gtx, ui.last_widget(gtx).size.y + gap_in(gtx, 12), NOTICES_HEIGHT, NOTICES_FLOOR)
		if ui.sized(gtx, {max = {0, room}}) {
			ui.scroll_box(gtx, fit = true)
			ui.column(gtx, gap = 24, align = .Start)
			for n, i in notices.ALL {
				component(gtx, n, u64(i + 1))
			}
			// WINDOWS is compiled on every OS so THIRD_PARTY.md can name what a
			// Windows build links. The dialog lists it only on Windows, where
			// those libraries are actually linked.
			when ODIN_OS == .Windows {
				for n, i in notices.WINDOWS {
					component(gtx, n, u64(len(notices.ALL) + i + 1))
				}
			}
		}
	}
	if close {
		m.notices_open = false
	}
}

// component is one component in the licences dialog: its name, its licence and a
// link to its page, then its notice, the lines kept as they were written.
@(private)
component :: proc(gtx: ^ui.Ctx, n: notices.Notice, key: u64, loc := #caller_location) {
	ui.column(gtx, gap = 4, align = .Start, key = key, loc = loc)
	primer.heading(gtx, n.name, level = 3, variant = .Small)
	primer.text(gtx, n.licence, .Small, color = primer.color(.Fg_Color_Muted))
	if primer.link(gtx, n.url, size = tok.TEXT_BODY_SIZE_SMALL) {
		ui.open_url(gtx, n.url)
	}
	primer.text(gtx, reflow(n.text, gtx.allocator), .Small, white_space = .Pre_Wrap)
}

/*
reflow joins the lines of each paragraph of a notice, which its licence wraps
at about 78 columns, so that the dialog wraps them at its own width. A blank
line ends a paragraph, and a line whose indent differs from the one before it,
or that starts a list item, starts on its own line.
*/
@(private)
reflow :: proc(text: string, allocator := context.allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	prev_indent := 0
	first := true
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		trimmed := strings.trim_space(line)
		indent := len(line) - len(strings.trim_left_space(line))
		if trimmed == "" {
			if !first {
				strings.write_string(&b, "\n\n")
			}
			first = true
			prev_indent = 0
			continue
		}
		if !first {
			list := strings.has_prefix(trimmed, "- ") || strings.has_prefix(trimmed, "* ")
			strings.write_byte(&b, '\n' if indent != prev_indent || list else ' ')
		}
		strings.write_string(&b, trimmed)
		first = false
		prev_indent = indent
	}
	return strings.to_string(b)
}

// about_mark is the mark at size, in the scheme's ink, its find in sea.
@(private)
about_mark :: proc(gtx: ^ui.Ctx, size: f32 = ABOUT_MARK_SIZE, loc := #caller_location) {
	p := ui.widget_open(gtx, loc = loc)
	mark.draw(gtx, {0, 0}, size, primer.color(.Fg_Color_Default), mark.SEA)
	ui.widget_close(gtx, &p, {size = {size, size}})
}

// licence_line is the licence leita runs under, in a line, as the licence
// dialog says it: whose, or that scanning and cleanup are free and how long
// the Pro evaluation has left; "" until the host says.
@(private)
licence_line :: proc(gtx: ^ui.Ctx) -> string {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	switch {
	case r == nil:
		return ""
	case r.licensed:
		return licensed_to(gtx, r)
	case r.trial_left > 0:
		return trf(gtx, .Free_Personal_Trial, trial_left(gtx, r))
	}
	return tr(.Free_Personal)
}
