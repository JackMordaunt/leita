package leita_view

import "core:strings"
import "core:time"

import "jm:ui"
import "jm:ui/ops"
import "jm:ui/primer"

import "../../version"
import "../command"
import "../msg"
import "../query"

/*
The licence. Licence in the settings menu opens a dialog that says whose licence leita
runs under, or that scanning and cleanup are free, with a link to buy Pro. The
key from the shop's receipt is pasted into its field, or a licence itself, or a
licence is opened from a file; the host exchanges a key for its licence, checks
the licence, and the dialog shows the licence it now runs under, or why it would
not take it. The key is the one thing leita sends, and the dialog says so.
A stored line that no longer verifies is exchanged once more.
*/

// BUY_URL is where Buy a licence goes, unless LEITA_BUY_URL names another, as
// for the shop's sandbox.
BUY_URL :: "https://mordaunt.dev/leita/buy"
UPDATES_URL :: BUY_URL + "/#updates"

// Pro_Intent is a paid action asked while Pro was not open. None is nothing
// waiting. Change selects colouring by change once Pro is open. Report reopens
// the export dialog on the format already chosen and does not write a file.
Pro_Intent :: enum {
	None,
	Change,
	Report,
}

// licence_item is the settings menu's Licence, named for the licence leita runs
// under. Returns true on the frame it is chosen.
@(private)
licence_item :: proc(gtx: ^ui.Ctx, menu: ^primer.Action_Menu) -> bool {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	licensed := r != nil && r.licensed
	return primer.action_menu_item(menu, tr(.Licence), leading = .Verified if licensed else .Key)
}

// licence_show opens the licence dialog, saying why first when a paid feature
// sent the person there.
@(private)
licence_show :: proc(m: ^Model, why: Maybe(msg.Msg) = nil) {
	m.licence_open = true
	m.licence_replace = false
	m.licence_focus = true
	m.licence_why = why
	m.licence_waiting = nil
	m.licence_answered = false
	m.licence_refreshing = false
}

/*
unlocked is whether Pro works, as the host last said: this build's
paid-through grant, or the 30-day evaluation. On the first frame, before the
host can have said,
they do, so the window does not open on a lock it then takes away. After it, no
answer means locked: a host that never answers must not leave them open.
*/
@(private)
unlocked :: proc(gtx: ^ui.Ctx, m: ^Model) -> bool {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	if r == nil {
		return !m.drawn
	}
	return r.unlocked
}

// trial_ended is an evaluation that is stored and no longer open. Before the
// host has answered, and when none has started, the paid controls stay usable:
// using one is what starts the evaluation.
@(private)
trial_ended :: proc(gtx: ^ui.Ctx, m: ^Model) -> bool {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	if r == nil {
		return false
	}
	return r.trial_begun && !r.unlocked
}

// change_open is colouring by change being available: the host has answered and
// Pro is open. Before that answer the segment does not select it.
@(private)
change_open :: proc(gtx: ^ui.Ctx, m: ^Model) -> bool {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	return r != nil && r.unlocked
}

// ask_change remembers colouring by change. An evaluation that is over opens
// the licence dialog so a later activation can select it. One that has not
// started begins only when an earlier snapshot of this scan can be read:
// saving the first scan, or choosing Change with nothing usable to compare,
// does not start it and does not switch colour. A paid or already-open
// evaluation never reaches here.
@(private)
ask_change :: proc(gtx: ^ui.Ctx, m: ^Model) {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	if r == nil {
		return
	}
	if r.trial_begun {
		if !r.unlocked {
			m.pro_intent = .Change
			m.pro_intent_scan = m.generation
			licence_show(m, msg.Msg.Change_Locked)
		}
		return
	}
	why, ready := compare_readiness(gtx, m)
	if !ready {
		m.pro_intent = .None
		m.compare_note = why
		primer.toast_push(&m.toasts, tr(why), .Warning)
		return
	}
	m.compare_note = nil
	m.pro_intent = .Change
	m.pro_intent_scan = m.generation
	ui.command(gtx, command.Command(command.Begin_Trial{}))
}

// compare_readiness says whether this scan can be compared with an earlier one
// that loaded. A listed snapshot whose body did not load is not "no earlier
// scan", and it is not a reason to start the evaluation.
@(private)
compare_readiness :: proc(gtx: ^ui.Ctx, m: ^Model) -> (why: msg.Msg, ready: bool) {
	h, _ := ui.need(gtx, query.History{generation = m.generation}, query.History_Result)
	if h == nil || h.generation != m.generation || !h.ready {
		return .Change_Needs_Scan, false
	}
	if !h.kept {
		return .Not_Kept, false
	}
	if h.compared.id != 0 && !h.failed {
		return .None, true
	}
	// A listed snapshot that did not load is not "no earlier scan".
	if h.failed || len(h.snapshots) > 0 {
		return .Earlier_Unreadable, false
	}
	return .Change_Needs_Scan, false
}

// resume_pro_intent applies a remembered action once Pro is open on the same
// scan. A report reopens its dialog and does not write a file or open the save
// dialog. A changed scan forgets the action before this runs.
@(private)
resume_pro_intent :: proc(gtx: ^ui.Ctx, m: ^Model) {
	if m.pro_intent == .None {
		return
	}
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	if r == nil || !r.unlocked {
		return
	}
	if m.pro_intent_scan != m.generation {
		m.pro_intent = .None
		return
	}
	switch m.pro_intent {
	case .None:
	case .Change:
		m.colour = .Change
	case .Report:
		m.export_open = true
		m.export_picking = false
	}
	m.pro_intent = .None
}

// licence_dialog is the licence: whose it is, and a field to give leita another.
@(private)
licence_dialog :: proc(gtx: ^ui.Ctx, m: ^Model) {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	for e in ui.events(gtx, LICENCE_PICK) {
		if e.kind == .Picked && e.text != "" && r != nil && len(e.text) <= command.MAX_PATH {
			send_licence(gtx, m, r, e.text, file = true)
		}
	}
	if r != nil {
		if waiting, ok := m.licence_waiting.?; ok && r.offered != waiting {
			m.licence_waiting = nil
			m.licence_answered = true
			if r.problem == "" && !m.licence_refreshing {
				ui.text_set(&m.licence_text, "")
			}
		}
	}
	if !m.licence_open || r == nil {
		return
	}
	pasted := ui.text_string(&m.licence_text)
	close, add, buy, back := false, false, false, false
	replacing := r.licensed && m.licence_replace
	// Buy sits at the footer's start, Close at its end. A licensed copy
	// that is replacing its licence has Cancel beside Close, and Renew
	// where its coverage ended with the build in use.
	buttons: [3]primer.Dialog_Button
	nbuttons := 0
	if !r.licensed {
		buttons[0] = {
			content  = tr(.Buy_Licence),
			type     = .Primary if pasted == "" else .Default,
			trailing = .Link_External,
			leading  = true,
			clicked  = &buy,
		}
		nbuttons = 1
	} else if !r.build_covered && r.paid_through != "" && r.release_at != "" {
		buttons[0] = {
			content  = tr(.Renew_Licence),
			type     = .Primary if !replacing && !r.can_refresh else .Default,
			trailing = .Link_External,
			leading  = true,
			clicked  = &buy,
		}
		nbuttons = 1
	}
	if replacing {
		buttons[nbuttons] = {
			content = tr(.Cancel),
			clicked = &back,
		}
		nbuttons += 1
	}
	buttons[nbuttons] = {
		content = tr(.Close),
		clicked = &close,
	}
	nbuttons += 1
	// Escape in replace mode goes back to the licence; it does not close.
	shown := true
	open := &m.licence_open if !replacing else &shown

	if primer.dialog(
		gtx,
		open,
		tr(.Licence),
		// The trial's countdown follows the title in the header.
		subtitle = trial_left(gtx, r) if !r.licensed && r.trial_left > 0 else "",
		footer = buttons[:nbuttons],
		subtitle_inline = true,
		width = .Large,
		height = .Auto,
		narrow = .Fullscreen,
		align = .Top,
	) {
		ui.column(gtx, gap = gap_in(gtx, 12), align = .Fill)
		if why, ok := m.licence_why.?; ok && !r.unlocked {
			// An offer to unlock, not a fault: the neutral tone with a lock.
			primer.inline_message(gtx, locked_text(gtx, why), .None, leading = .Lock)
		}
		if r.renewal != "" && !r.licensed {
			primer.inline_message(gtx, trf(gtx, .Renewal_Failed, r.renewal), .Warning)
		}
		if r.licensed {
			primer.heading(gtx, licensed_to(gtx, r), level = 2, variant = .Small)
			if line := build_rights(gtx, r, gtx.allocator); line != "" {
				// A date that leaves this build out is a warning, not small print.
				if !r.build_covered && r.release_at != "" {
					primer.inline_message(gtx, line, .Warning, .Small)
				} else {
					primer.text(gtx, line, .Small, color = primer.color(.Fg_Color_Muted))
				}
			}
			primer.text(
				gtx,
				tr(.Licence_Year_Summary),
				.Small,
				color = primer.color(.Fg_Color_Muted),
			)
		}
		problem := r.problem if m.licence_answered else ""
		if m.licence_answered && r.refresh_current {
			primer.inline_message(gtx, tr(.Licence_Refresh_Current))
		}
		// A licensed copy keeps its key field behind a button; a free one shows it.
		if r.licensed && !m.licence_replace {
			if ui.wrap(gtx, gap = 8) {
				if primer.button(gtx, tr(.Replace_Licence), leading = .Key) {
					m.licence_replace = true
					m.licence_focus = true
				}
				licence_refresh_button(gtx, m, r)
			}
			if problem != "" {
				primer.inline_message(gtx, problem, .Critical)
			}
		} else {
			if ui.column(gtx, gap = 4, align = .Fill) {
				// The label carries the privacy note: what happens to the key.
				if ui.row(gtx, gap = 4, align = .Center) {
					primer.text(
						gtx,
						tr(.Replace_Licence) if r.licensed else tr(.Add_A_Licence),
						weight = .Semibold,
					)
					primer.icon_button(
						gtx,
						.Info,
						tr(.Licence_Key_About),
						.Invisible,
						.Small,
						description = trf(gtx, .Licence_Privacy, version.PRODUCT),
						tooltip_direction = .E,
					)
				}
				if primer.form_control(
					gtx,
					tr(.Replace_Licence) if r.licensed else tr(.Add_A_Licence),
					hide_label = true,
					validation = problem,
				) {
					field := primer.text_input(
						gtx,
						&m.licence_text,
						placeholder = tr(.Licence_Caption),
						block = true,
						validation = .Error if problem != "" else .None,
						name = tr(.Licence_To_Add),
					)
					// Typing goes straight into the key field once per opening.
					if m.licence_focus {
						if field.focused {
							m.licence_focus = false
						} else {
							ui.focus_request(gtx, field.id)
						}
					}
					add ||= field.submitted
					// An error is about the text it was given, not the one being typed.
					if field.changed {
						m.licence_answered = false
					}
				}
			}
			if ui.wrap(gtx, gap = 8) {
				// The label and width hold while a key is added: the spinner takes the icon's place.
				if primer.button(
					gtx,
					tr(.Add_Licence),
					.Primary if pasted != "" else .Default,
					leading = .Plus,
					name = tr(.Adding) if r.activating else "",
					loading = r.activating,
					state = .Live if pasted != "" && !r.activating else .Disabled,
				) {
					add = true
				}
				if primer.button(gtx, tr(.Open_Licence_File), .Invisible, leading = .File) {
					ui.pick_file(gtx, LICENCE_PICK)
				}
				if !r.licensed {
					licence_refresh_button(gtx, m, r)
				}
				// A short window has no line for what Pro adds: the icon beside the
				// buttons says it, with the free boundary and the paid year.
				if compact(gtx) && !r.licensed {
					primer.icon_button(
						gtx,
						.Info,
						tr(.Licence_Pro_About),
						.Invisible,
						.XSmall,
						description = pro_about(gtx),
						tooltip_direction = .N,
					)
				}
			}
		}
		if !r.licensed && !compact(gtx) {
			muted := primer.color(.Fg_Color_Muted)
			// One line says what Pro adds; the free boundary and the paid year sit behind the icon.
			if ui.row(gtx, gap = 4, align = .Center) {
				// The line wraps in the room the icon leaves, so that a longer language
				// keeps the icon in the dialog.
				if ui.sized(gtx, {max = {gtx.constraints.max.x - 28, 0}}) {
					primer.text(gtx, tr(.Licence_Pro_Adds), .Small, color = muted)
				}
				primer.icon_button(
					gtx,
					.Info,
					tr(.Licence_Pro_About),
					.Invisible,
					.XSmall,
					description = strings.concatenate(
						{tr(.Licence_Free_Summary), " ", tr(.Licence_Year_Summary)},
						gtx.allocator,
					),
					tooltip_direction = .E,
				)
			}
		}

		if r.licensed {
			// The order and when it was issued are state; what the licence covers is
			// prose, so it sits behind the icon.
			if ui.wrap(gtx, gap = 4, line_gap = 4, align = .Center) {
				primer.text(
					gtx,
					trf(gtx, .Licence_Details, r.tier, r.order, date_of(gtx, r.issued)),
					.Small,
					color = primer.color(.Fg_Color_Muted),
				)
				primer.icon_button(
					gtx,
					.Info,
					tr(.Licence_More),
					.Invisible,
					.XSmall,
					description = tr(.Licence_Terms),
					tooltip_direction = .E,
				)
			}
		}
	}
	if buy {
		url := UPDATES_URL if r.licensed else BUY_URL
		ui.open_url(gtx, m.buy_url if m.buy_url != "" else url)
	}
	if close {
		m.licence_open = false
	}
	// This runs only when the dialog was open at the start of the frame, so a
	// false flag now is a dismiss. Replace mode closes `shown`, not this, and
	// keeps a waiting action.
	if !m.licence_open {
		m.pro_intent = .None
	}
	if back || (replacing && !shown) {
		m.licence_replace = false
		m.licence_answered = false
		ui.text_set(&m.licence_text, "")
	}
	if add && pasted != "" && !r.activating && len(pasted) <= command.MAX_PATH {
		send_licence(gtx, m, r, pasted, file = false)
	}
}

// An explicit refresh exchanges only the saved receipt key, without replacing
// the licence already in use unless the returned line verifies and is kept.
@(private)
licence_refresh_button :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Licence_Result) {
	if !r.can_refresh {
		return
	}
	if primer.button(
		gtx,
		tr(.Refresh_Licence),
		.Primary if r.licensed && !r.build_covered else .Default,
		leading = .Sync,
		loading = r.activating,
		state = .Disabled if r.activating else .Live,
		description = trf(gtx, .Licence_Privacy, version.PRODUCT),
	) {
		m.licence_waiting = r.offered
		m.licence_answered = false
		m.licence_refreshing = true
		ui.command(gtx, command.Command(command.Add_Licence{refresh = true}))
	}
}

// pro_about is what Pro adds, the free boundary and the paid year, in one text.
@(private)
pro_about :: proc(gtx: ^ui.Ctx) -> string {
	return strings.concatenate(
		{tr(.Licence_Pro_Adds), " ", tr(.Licence_Free_Summary), " ", tr(.Licence_Year_Summary)},
		gtx.allocator,
	)
}

// date_of is the day of an RFC 3339 timestamp in the order and words of the
// language in use, as every date in the window is; anything else is shown as
// it came.
@(private)
date_of :: proc(gtx: ^ui.Ctx, s: string) -> string {
	if len(s) >= 10 && s[4] == '-' && s[7] == '-' && (len(s) == 10 || s[10] == 'T') {
		_, y := digits(s[0:4])
		month, mo := digits(s[5:7])
		day, d := digits(s[8:10])
		if y && mo && d && month >= 1 && month <= 12 && day >= 1 && day <= 31 {
			return date_text(day, time.Month(month), s[0:4], .Date_Year, gtx.allocator)
		}
	}
	return s
}

// digits reads s as a number, ok when it is all decimal digits.
@(private)
digits :: proc(s: string) -> (n: int, ok: bool) {
	for c in transmute([]u8)s {
		if c < '0' || c > '9' {
			return 0, false
		}
		n = n * 10 + int(c - '0')
	}
	return n, len(s) > 0
}

// licensed_to says whose licence leita runs under.
@(private)
licensed_to :: proc(gtx: ^ui.Ctx, r: ^query.Licence_Result) -> string {
	return trf(gtx, .Licensed_To, r.licensee)
}

// build_rights names the paid-through date and whether this installed
// build is inside it. A date that does not cover this build does not say
// the application expired.
@(private)
build_rights :: proc(
	gtx: ^ui.Ctx,
	r: ^query.Licence_Result,
	allocator := context.allocator,
) -> string {
	if r.paid_through == "" {
		return ""
	}
	//review:ignore odin-allocator-contract the two parts are frame strings from gtx; the caller's allocator takes the joined result
	cover := trf(gtx, .Licence_Coverage, date_of(gtx, r.paid_through))
	build: string
	switch {
	case r.release_at == "":
		build = tr(.Licence_Build_Unstamped)
	case r.build_covered:
		build = tr(.Licence_Build_Covered)
	case:
		build = trf(gtx, .Licence_Build_Later, date_of(gtx, r.release_at))
	}
	return strings.concatenate({cover, " ", build}, allocator)
}

// trial_left says how long the trial of the paid features has left.
@(private)
trial_left :: proc(gtx: ^ui.Ctx, r: ^query.Licence_Result) -> string {
	return trf(gtx, .Trial_Left, r.trial_left)
}

// send_licence offers text: a licence key, a licence, or the path of a file
// holding one.
@(private)
send_licence :: proc(gtx: ^ui.Ctx, m: ^Model, r: ^query.Licence_Result, text: string, file: bool) {
	m.licence_waiting = r.offered
	m.licence_refreshing = false
	ui.command(
		gtx,
		command.Command(command.Add_Licence{text = command.text_make(text), file = file}),
	)
}

// licence_notices restores an evicted sticky notice unless the user dismissed it.
// Trial dismissal is kept between runs; renewal dismissal lasts this session.
@(private)
licence_notices :: proc(gtx: ^ui.Ctx, m: ^Model) {
	r, _ := ui.need(gtx, query.Licence{}, query.Licence_Result)
	if r == nil {
		return
	}
	renewal := r.renewal != "" && !r.licensed
	trial := r.trial_begun && !r.unlocked
	for &item in m.toasts.items {
		if item.id == m.renewal_toast && !renewal {
			primer.toast_dismiss(&m.toasts, item.id)
		}
		if item.id == m.trial_toast && !trial {
			primer.toast_dismiss(&m.toasts, item.id)
		}
	}
	renewal_live, trial_live := false, false
	for item in m.toasts.items {
		renewal_live ||= item.id == m.renewal_toast && !item.leaving
		trial_live ||= item.id == m.trial_toast && !item.leaving
	}
	if renewal && !m.renewal_seen && !renewal_live {
		m.renewal_toast = primer.toast_push(
			&m.toasts,
			trf(gtx, .Renewal_Failed, r.renewal),
			.Warning,
			opts = {timeout = primer.TOAST_STICKY},
		)
	}
	if trial && m.settings_read && !m.trial_seen && !trial_live {
		m.trial_toast = primer.toast_push(
			&m.toasts,
			tr(.Trial_Ended_Title),
			.Warning,
			opts = {
				detail = tr(.Trial_Ended_Body),
				action = tr(.Add_Licence),
				timeout = primer.TOAST_STICKY,
			},
		)
	}
}

// locked_text says why a paid feature opened the licence dialog once the trial
// is over: .Reports_Locked for Export, .Change_Locked for colouring by change.
@(private)
locked_text :: proc(gtx: ^ui.Ctx, why: msg.Msg) -> string {
	return trf(gtx, why, version.PRODUCT)
}

// LICENCE_PICK is the area the file dialog answers, as EXPORT_PICK is.
@(private)
LICENCE_PICK :: ops.Area_Id(0x6c65_6974_616c_6963) // "leitalic"
