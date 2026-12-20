// DOM handle wiring, text updates, and UI rendering for Orchard Idle.
//
// Each callback ID is mapped to a DOM listener via an integer value, which makes is easier for
// bridge.js and the Odin side to communicate. A callback just says which ID it is for, so we get
// to just use one procedure for all.
//
package game

import "core:math"
import "core:strconv"
import "../dom"
import "../sim"

// ------------------------------------------------------------------------------------------------
// Lifecycle and browser event callback IDs.
CB_FRAME :: 0
CB_VISIBILITY :: 1
CB_BEFORE_UNLOAD :: 2

// Static button callback IDs.
CB_PICK :: 10
CB_SAVE :: 11
CB_RESET :: 12
CB_PRESTIGE :: 13
CB_DISMISS_OFFLINE :: 14

// Dynamic row callback ID ranges (base + enum ordinal).
CB_PLOT_BASE :: 20
CB_UPGRADE_BASE :: 40

// ------------------------------------------------------------------------------------------------
// Text_Buf formats short UI labels directly on the stack.
Text_Buf :: struct {
	buf: [256]u8,
	pos: int,
}

// ------------------------------------------------------------------------------------------------
// text_append_str appends `s` to `w`, while being aware of buffer capacity.
text_append_str :: proc(w: ^Text_Buf, s: string) {
	if w.pos >= len(w.buf) {
		return
	}
	n := min(len(s), len(w.buf) - w.pos)
	copy(w.buf[w.pos:w.pos + n], s[:n])
	w.pos += n
}

// ------------------------------------------------------------------------------------------------
// text_append_int appends a signed integer to `w`, assuming base 10.
text_append_int :: proc(w: ^Text_Buf, v: i64) {
	tmp: [32]u8
	text_append_str(w, strconv.write_int(tmp[:], v, 10))
}

// ------------------------------------------------------------------------------------------------
// text_append_number appends a formatted value like "1.25K" to `w`.
text_append_number :: proc(w: ^Text_Buf, v: f64) {
	tmp: [64]u8
	text_append_str(w, sim.format_number(v, tmp[:]))
}

// ------------------------------------------------------------------------------------------------
// text_append_rate appends a formatted rate like "0.5" to `w`.
text_append_rate :: proc(w: ^Text_Buf, v: f64) {
	tmp: [64]u8
	text_append_str(w, sim.format_rate(v, tmp[:]))
}

// ------------------------------------------------------------------------------------------------
// text_append_duration appends a formatted duration like "45 seconds" to `w`.
text_append_duration :: proc(w: ^Text_Buf, sec: f64) {
	tmp: [64]u8
	text_append_str(w, sim.format_duration(sec, tmp[:]))
}

// ------------------------------------------------------------------------------------------------
// text_string returns a string slice over the characters in `w`.
text_string :: proc(w: ^Text_Buf) -> string {
	return string(w.buf[:w.pos])
}

// ------------------------------------------------------------------------------------------------
// Cached_Text stores the previous UTF8 string so unchanged frames skip DOM writes.
Cached_Text :: struct {
	buf:   [256]u8,
	len:   int,
	valid: bool,
}

// ------------------------------------------------------------------------------------------------
// Cached_Val avoids redundant DOM attribute or style mutations for comparable values.
Cached_Val :: struct($T: typeid) {
	value: T,
	valid: bool,
}

// ------------------------------------------------------------------------------------------------
// cache_changed updates `c` and returns true only when `next` differs from the stored value.
cache_changed :: proc(c: ^Cached_Val($T), next: T) -> bool {
	if c.valid && c.value == next {
		return false
	}
	c.value = next
	c.valid = true
	return true
}

// ------------------------------------------------------------------------------------------------
// set_text_cached writes `textContent` on `el` only when `s` differs from `cache`.
// This leads to less DOM churn, no need to update anything if nothing had changed.
set_text_cached :: proc(cache: ^Cached_Text, el: dom.Handle, s: string) {
	if !dom.is_valid(el) {
		return
	}
	if cache.valid && cache.len == len(s) && string(cache.buf[:cache.len]) == s {
		return
	}
	n := min(len(s), len(cache.buf))
	copy(cache.buf[:n], s[:n])
	cache.len = n
	cache.valid = true
	dom.set(el, "textContent", s)
}

// ------------------------------------------------------------------------------------------------
// Plot_Row holds DOM handles and caches for one farm plot row.
Plot_Row :: struct {
	owned_el:       dom.Handle,
	sub_el:         dom.Handle,
	btn_el:         dom.Handle,
	owned_text:     Cached_Text,
	sub_text:       Cached_Text,
	btn_text:       Cached_Text,
	disabled_cache: Cached_Val(bool),
}

// ------------------------------------------------------------------------------------------------
// Upgrade_Row holds DOM handles and caches for one upgrade row.
Upgrade_Row :: struct {
	row_el:         dom.Handle,
	btn_el:         dom.Handle,
	btn_text:       Cached_Text,
	disabled_cache: Cached_Val(bool),
	owned_cache:    Cached_Val(bool),
}

// ------------------------------------------------------------------------------------------------
// Ui_State owns all DOM element handles, cached display values and confirmation expiry timers.
Ui_State :: struct {
	// Static page handles bound once in ui_init().
	season_pill:      dom.Handle,
	btn_save:         dom.Handle,
	btn_reset:        dom.Handle,
	offline_banner:   dom.Handle,
	offline_text:     dom.Handle,
	fruit_total:      dom.Handle,
	fruit_rate:       dom.Handle,
	seed_badge:       dom.Handle,
	btn_pick:         dom.Handle,
	season_fruit:     dom.Handle,
	pending_seeds:    dom.Handle,
	seed_bar:         dom.Handle,
	seed_hint:        dom.Handle,
	btn_prestige:     dom.Handle,

	// Dynamic rows generated at startup inside #plot-list and #upgrade-list.
	plots:            [sim.Plot_Id]Plot_Row,
	upgrades:         [sim.Upgrade_Id]Upgrade_Row,

	// Text and attribute caches.
	t_season:         Cached_Text,
	t_save:           Cached_Text,
	t_reset:          Cached_Text,
	t_fruit:          Cached_Text,
	t_rate:           Cached_Text,
	t_seed_badge:     Cached_Text,
	t_pick:           Cached_Text,
	t_season_fruit:   Cached_Text,
	t_pending_seeds:  Cached_Text,
	t_seed_hint:      Cached_Text,
	t_prestige_btn:   Cached_Text,

	bar_pct:          Cached_Val(int),
	prestige_off:     Cached_Val(bool),
	prestige_armed:   Cached_Val(bool),
	reset_armed:      Cached_Val(bool),

	// Expiry timestamps in ms for Save flash and confirmations.
	save_flash_until_ms:       f64,
	reset_confirm_until_ms:    f64,
	prestige_confirm_until_ms: f64,
}

// ------------------------------------------------------------------------------------------------
// bind_click_by_id looks up DOM element `id`, attaches a click listener, and returns its handle.
@(private)
bind_click_by_id :: proc(id: string, cb_id: u32) -> dom.Handle {
	el := dom.get_element_by_id(id)
	if dom.is_valid(el) {
		dom.add_event_listener(el, "click", cb_id)
	}
	return el
}

// ------------------------------------------------------------------------------------------------
// create_element_with creates an element with optional CSS class and textContent.
@(private)
create_element_with :: proc(tag, class_name, text: string) -> dom.Handle {
	el := dom.create_element(tag)
	if len(class_name) > 0 {
		dom.set(el, "className", class_name)
	}
	if len(text) > 0 {
		dom.set(el, "textContent", text)
	}
	return el
}

// ------------------------------------------------------------------------------------------------
// toggle_class adds or removes a CSS class on `el` when the handle is valid.
@(private)
toggle_class :: proc(el: dom.Handle, class_name: string, enabled: bool) {
	if !dom.is_valid(el) {
		return
	}
	if enabled {
		dom.add_class(el, class_name)
	} else {
		dom.remove_class(el, class_name)
	}
}

// ------------------------------------------------------------------------------------------------
// ui_bind_static_elements hides the startup banner and binds all static page controls.
@(private)
ui_bind_static_elements :: proc(u: ^Ui_State) {
	status := dom.get_element_by_id("status")
	if dom.is_valid(status) {
		dom.set_style(status, "display", "none")
		dom.release(status)
	}

	u.season_pill = dom.get_element_by_id("season-pill")
	u.btn_save = bind_click_by_id("btn-save", CB_SAVE)
	u.btn_reset = bind_click_by_id("btn-reset", CB_RESET)

	u.offline_banner = dom.get_element_by_id("offline-banner")
	u.offline_text = dom.get_element_by_id("offline-text")
	dismiss := bind_click_by_id("btn-dismiss-offline", CB_DISMISS_OFFLINE)
	dom.release(dismiss)

	u.fruit_total = dom.get_element_by_id("fruit-total")
	u.fruit_rate = dom.get_element_by_id("fruit-rate")
	u.seed_badge = dom.get_element_by_id("seed-badge")
	u.btn_pick = bind_click_by_id("btn-pick", CB_PICK)

	u.season_fruit = dom.get_element_by_id("season-fruit")
	u.pending_seeds = dom.get_element_by_id("pending-seeds")
	u.seed_bar = dom.get_element_by_id("seed-progress-fill")
	u.seed_hint = dom.get_element_by_id("seed-hint")
	u.btn_prestige = bind_click_by_id("btn-prestige", CB_PRESTIGE)
}

// ------------------------------------------------------------------------------------------------
// ui_init_plot_list generates DOM rows for every Plot_Id inside #plot-list.
@(private)
ui_init_plot_list :: proc(u: ^Ui_State) {
	plot_list := dom.get_element_by_id("plot-list")
	if !dom.is_valid(plot_list) {
		return
	}
	defer dom.release(plot_list)

	for id in sim.Plot_Id {
		def := sim.PLOT_DEFS[id]
		row := create_element_with("div", "item-row", "")
		info := create_element_with("div", "item-info", "")
		head := create_element_with("div", "item-head", "")
		name_el := create_element_with("span", "item-name", def.name)
		owned_el := create_element_with("span", "item-owned", "0")
		sub_el := create_element_with("div", "item-sub", "")
		btn_el := create_element_with("button", "btn btn-buy", "")
		dom.set(btn_el, "type", "button")
		dom.add_event_listener(btn_el, "click", CB_PLOT_BASE + u32(id))

		dom.append_child(head, name_el)
		dom.append_child(head, owned_el)
		dom.append_child(info, head)
		dom.append_child(info, sub_el)
		dom.append_child(row, info)
		dom.append_child(row, btn_el)
		dom.append_child(plot_list, row)

		dom.release(name_el)
		dom.release(head)
		dom.release(info)
		dom.release(row)

		u.plots[id] = Plot_Row {
			owned_el = owned_el,
			sub_el   = sub_el,
			btn_el   = btn_el,
		}
	}
}

// ------------------------------------------------------------------------------------------------
// ui_init_upgrade_list generates DOM rows for every Upgrade_Id inside #upgrade-list.
@(private)
ui_init_upgrade_list :: proc(u: ^Ui_State) {
	upgrade_list := dom.get_element_by_id("upgrade-list")
	if !dom.is_valid(upgrade_list) {
		return
	}
	defer dom.release(upgrade_list)

	for id in sim.Upgrade_Id {
		def := sim.UPGRADE_DEFS[id]
		row := create_element_with("div", "item-row", "")
		info := create_element_with("div", "item-info", "")
		name_el := create_element_with("div", "item-name", def.name)
		sub_el := create_element_with("div", "item-sub", def.desc)
		btn_el := create_element_with("button", "btn btn-buy", "")
		dom.set(btn_el, "type", "button")
		dom.add_event_listener(btn_el, "click", CB_UPGRADE_BASE + u32(id))

		dom.append_child(info, name_el)
		dom.append_child(info, sub_el)
		dom.append_child(row, info)
		dom.append_child(row, btn_el)
		dom.append_child(upgrade_list, row)

		dom.release(name_el)
		dom.release(sub_el)
		dom.release(info)

		u.upgrades[id] = Upgrade_Row {
			row_el = row,
			btn_el = btn_el,
		}
	}
}

// ------------------------------------------------------------------------------------------------
// ui_init hides the startup banner, binds static controls, and generates plot and upgrade rows.
ui_init :: proc() {
	u := &app.ui
	ui_bind_static_elements(u)
	ui_init_plot_list(u)
	ui_init_upgrade_list(u)
}

// ------------------------------------------------------------------------------------------------
// ui_show_offline displays the offline catchup summary banner.
ui_show_offline :: proc(elapsed_sec, gained: f64, capped: bool) {
	if !dom.is_valid(app.ui.offline_banner) || !dom.is_valid(app.ui.offline_text) {
		return
	}
	w: Text_Buf
	text_append_str(&w, "While away for ")
	text_append_duration(&w, elapsed_sec)
	if capped {
		text_append_str(&w, " (max)")
	}
	text_append_str(&w, ", your orchard harvested +")
	text_append_number(&w, gained)
	text_append_str(&w, " Fruit.")
	dom.set(app.ui.offline_text, "textContent", text_string(&w))
	dom.set_style(app.ui.offline_banner, "display", "flex")
}

// ------------------------------------------------------------------------------------------------
// ui_hide_offline hides the offline catchup banner.
ui_hide_offline :: proc() {
	if dom.is_valid(app.ui.offline_banner) {
		dom.set_style(app.ui.offline_banner, "display", "none")
	}
}

// ------------------------------------------------------------------------------------------------
// ui_flash_saved switches the Save button text to "Saved!" for 1.5 seconds.
ui_flash_saved :: proc(now: f64) {
	app.ui.save_flash_until_ms = now + 1500.0
	ui_render_stats(now)
}

// ------------------------------------------------------------------------------------------------
// ui_handle_reset arms or confirms a full game reset.
@(private)
ui_handle_reset :: proc(now: f64) {
	if now < app.ui.reset_confirm_until_ms {
		app.ui.reset_confirm_until_ms = 0.0
		app.ui.prestige_confirm_until_ms = 0.0
		sim.reset(&app.sim, now)
		ui_hide_offline()
		save_game(false)
		ui_refresh_all()
	} else {
		app.ui.reset_confirm_until_ms = now + 3000.0
		ui_render_stats(now)
	}
}

// ------------------------------------------------------------------------------------------------
// ui_handle_prestige arms or confirms starting a new season when golden seeds are pending.
@(private)
ui_handle_prestige :: proc(now: f64) {
	if sim.pending_golden_seeds(&app.sim) < 1.0 {
		return
	}
	if now < app.ui.prestige_confirm_until_ms {
		app.ui.prestige_confirm_until_ms = 0.0
		app.ui.reset_confirm_until_ms = 0.0
		sim.start_new_season(&app.sim, now)
		ui_hide_offline()
		save_game(false)
		ui_refresh_all()
	} else {
		app.ui.prestige_confirm_until_ms = now + 3000.0
		ui_render_stats(now)
	}
}

// ------------------------------------------------------------------------------------------------
// ui_on_callback routes button clicks to the correct callback procedure, based on the incoming 'id'
// as supplied by the JavaScript side.
ui_on_callback :: proc(id: u32) {
	now := dom.now()

	switch id {
	case CB_PICK:
		sim.pick_fruit(&app.sim)
		ui_render_stats(now)
		ui_render_lists(false)
		return
	case CB_SAVE:
		save_game(true)
		return
	case CB_DISMISS_OFFLINE:
		ui_hide_offline()
		return
	case CB_RESET:
		ui_handle_reset(now)
		return
	case CB_PRESTIGE:
		ui_handle_prestige(now)
		return
	}

	if id >= CB_PLOT_BASE && id < CB_PLOT_BASE + u32(len(sim.Plot_Id)) {
		plot_id := sim.Plot_Id(id - CB_PLOT_BASE)
		if sim.buy_plot(&app.sim, plot_id) {
			ui_refresh_all()
			save_game(false)
		}
		return
	}

	if id >= CB_UPGRADE_BASE && id < CB_UPGRADE_BASE + u32(len(sim.Upgrade_Id)) {
		up_id := sim.Upgrade_Id(id - CB_UPGRADE_BASE)
		if sim.buy_upgrade(&app.sim, up_id) {
			ui_refresh_all()
			save_game(false)
		}
	}
}

// ------------------------------------------------------------------------------------------------
// ui_refresh_all forces a full stats and list refresh.
ui_refresh_all :: proc() {
	now := dom.now()
	ui_render_stats(now)
	ui_render_lists(true)
}

// ------------------------------------------------------------------------------------------------
// ui_render_header updates the season pill, save flash label, and reset confirmation button.
@(private)
ui_render_header :: proc(u: ^Ui_State, s: ^sim.Game_State, now: f64) {
	w: Text_Buf

	text_append_str(&w, "Season ")
	text_append_int(&w, i64(s.season))
	set_text_cached(&u.t_season, u.season_pill, text_string(&w))

	save_label := (now < u.save_flash_until_ms) ? "Saved!" : "Save"
	set_text_cached(&u.t_save, u.btn_save, save_label)

	armed := now < u.reset_confirm_until_ms
	set_text_cached(&u.t_reset, u.btn_reset, armed ? "Confirm Reset?" : "Reset")
	if cache_changed(&u.reset_armed, armed) {
		toggle_class(u.btn_reset, "btn-danger-armed", armed)
	}
}

// ------------------------------------------------------------------------------------------------
// ui_render_fruit_counters updates total fruit, rate per second, golden seed badge, and pick label.
@(private)
ui_render_fruit_counters :: proc(u: ^Ui_State, s: ^sim.Game_State) {
	w: Text_Buf

	text_append_number(&w, math.floor(s.fruit))
	set_text_cached(&u.t_fruit, u.fruit_total, text_string(&w))

	w.pos = 0
	text_append_rate(&w, s.fruit_per_sec)
	text_append_str(&w, " /s")
	set_text_cached(&u.t_rate, u.fruit_rate, text_string(&w))

	seeds := s.golden_seeds
	bonus_pct := seeds * sim.SEED_BONUS_PER_UNIT * 100.0
	w.pos = 0
	text_append_number(&w, seeds)
	text_append_str(&w, seeds == 1.0 ? " Golden Seed (+" : " Golden Seeds (+")
	text_append_number(&w, bonus_pct)
	text_append_str(&w, "%)")
	set_text_cached(&u.t_seed_badge, u.seed_badge, text_string(&w))

	w.pos = 0
	text_append_str(&w, "Pick Fruit (+")
	text_append_number(&w, s.fruit_per_click)
	text_append_str(&w, ")")
	set_text_cached(&u.t_pick, u.btn_pick, text_string(&w))
}

// ------------------------------------------------------------------------------------------------
// ui_render_prestige_progress updates season fruit, pending seeds, progress bar, and hints.
@(private)
ui_render_prestige_progress :: proc(u: ^Ui_State, s: ^sim.Game_State, pending: f64) {
	w: Text_Buf

	text_append_number(&w, math.floor(s.season_fruit))
	set_text_cached(&u.t_season_fruit, u.season_fruit, text_string(&w))

	w.pos = 0
	text_append_str(&w, "+")
	text_append_number(&w, pending)
	set_text_cached(&u.t_pending_seeds, u.pending_seeds, text_string(&w))

	percentage := clamp(int(math.floor(sim.next_seed_progress(s) * 100.0)), 0, 100)
	if cache_changed(&u.bar_pct, percentage) && dom.is_valid(u.seed_bar) {
		w.pos = 0
		text_append_int(&w, i64(percentage))
		text_append_str(&w, "%")
		dom.set_style(u.seed_bar, "width", text_string(&w))
	}

	remaining := math.ceil(max(0.0, sim.next_seed_threshold(s) - s.season_fruit))
	w.pos = 0
	text_append_number(&w, remaining)
	text_append_str(&w, pending < 1.0 ? " more Fruit for 1st Golden Seed" : " more Fruit for next seed")
	set_text_cached(&u.t_seed_hint, u.seed_hint, text_string(&w))
}

// ------------------------------------------------------------------------------------------------
// ui_render_prestige_button updates the prestige button disabled state, armed style, and label.
@(private)
ui_render_prestige_button :: proc(u: ^Ui_State, pending: f64, now: f64) {
	can_prestige := pending >= 1.0
	if !can_prestige {
		u.prestige_confirm_until_ms = 0.0
	}
	if cache_changed(&u.prestige_off, !can_prestige) && dom.is_valid(u.btn_prestige) {
		dom.set_bool(u.btn_prestige, "disabled", !can_prestige)
	}

	prestige_armed := can_prestige && now < u.prestige_confirm_until_ms
	if cache_changed(&u.prestige_armed, prestige_armed) {
		toggle_class(u.btn_prestige, "btn-gold-armed", prestige_armed)
	}

	w: Text_Buf
	if !can_prestige {
		text_append_str(&w, "Need ")
		text_append_number(&w, sim.PRESTIGE_THRESHOLD)
		text_append_str(&w, " Season Fruit")
	} else if prestige_armed {
		text_append_str(&w, "Confirm New Season?")
	} else {
		text_append_str(&w, "Start New Season (+")
		text_append_number(&w, pending)
		text_append_str(&w, pending == 1.0 ? " Seed)" : " Seeds)")
	}
	set_text_cached(&u.t_prestige_btn, u.btn_prestige, text_string(&w))
}

// ------------------------------------------------------------------------------------------------
// ui_render_prestige updates season fruit, pending seeds, progress bar, hint, and prestige button.
@(private)
ui_render_prestige :: proc(u: ^Ui_State, s: ^sim.Game_State, now: f64) {
	pending := sim.pending_golden_seeds(s)
	ui_render_prestige_progress(u, s, pending)
	ui_render_prestige_button(u, pending, now)
}

// ------------------------------------------------------------------------------------------------
// ui_render_stats updates counters, prestige progress, and confirmation buttons.
ui_render_stats :: proc(now: f64) {
	u := &app.ui
	s := &app.sim
	ui_render_header(u, s, now)
	ui_render_fruit_counters(u, s)
	ui_render_prestige(u, s, now)
}

// ------------------------------------------------------------------------------------------------
// ui_format_plot_subtitle formats the per second rate summary for one plot row.
@(private)
ui_format_plot_subtitle :: proc(w: ^Text_Buf, unit_rate: f64, owned: int) -> string {
	w.pos = 0
	text_append_str(w, "+")
	text_append_rate(w, unit_rate)
	text_append_str(w, "/s each")
	if owned > 0 {
		text_append_str(w, ", ")
		text_append_rate(w, unit_rate * f64(owned))
		text_append_str(w, "/s total")
	}
	return text_string(w)
}

// ------------------------------------------------------------------------------------------------
// ui_format_buy_label formats a purchase button label, showing "Maxed" when cost is, well, maxed.
@(private)
ui_format_buy_label :: proc(w: ^Text_Buf, cost: f64) -> string {
	w.pos = 0
	if math.is_nan(cost) || math.is_inf(cost, 0) {
		text_append_str(w, "Maxed")
	} else {
		text_append_str(w, "Buy (")
		text_append_number(w, cost)
		text_append_str(w, ")")
	}
	return text_string(w)
}

// ------------------------------------------------------------------------------------------------
// ui_render_plot_row updates a single plot row using cached DOM writes.
@(private)
ui_render_plot_row :: proc(row: ^Plot_Row, s: ^sim.Game_State, id: sim.Plot_Id, force: bool) {
	w: Text_Buf
	owned := s.plot_counts[id]
	unit_rate := sim.plot_unit_rate(s, id)
	cost := sim.plot_cost(s, id)
	disabled := !sim.can_buy_plot(s, id)

	text_append_int(&w, i64(owned))
	set_text_cached(&row.owned_text, row.owned_el, text_string(&w))

	set_text_cached(&row.sub_text, row.sub_el, ui_format_plot_subtitle(&w, unit_rate, owned))
	set_text_cached(&row.btn_text, row.btn_el, ui_format_buy_label(&w, cost))

	if force || cache_changed(&row.disabled_cache, disabled) {
		dom.set_bool(row.btn_el, "disabled", disabled)
	}
}

// ------------------------------------------------------------------------------------------------
// ui_render_plots updates every plot row using cached DOM writes.
@(private)
ui_render_plots :: proc(u: ^Ui_State, s: ^sim.Game_State, force: bool) {
	for id in sim.Plot_Id {
		ui_render_plot_row(&u.plots[id], s, id, force)
	}
}

// ------------------------------------------------------------------------------------------------
// ui_render_upgrades updates every upgrade row using cached DOM writes.
@(private)
ui_render_upgrades :: proc(u: ^Ui_State, s: ^sim.Game_State, force: bool) {
	w: Text_Buf

	for id in sim.Upgrade_Id {
		row := &u.upgrades[id]
		def := sim.UPGRADE_DEFS[id]
		is_owned := id in s.upgrades
		disabled := !sim.can_buy_upgrade(s, id)

		label := is_owned ? "Owned" : ui_format_buy_label(&w, def.cost)
		set_text_cached(&row.btn_text, row.btn_el, label)

		if force || cache_changed(&row.disabled_cache, disabled) {
			dom.set_bool(row.btn_el, "disabled", disabled)
		}

		if force || cache_changed(&row.owned_cache, is_owned) {
			toggle_class(row.row_el, "item-done", is_owned)
		}
	}
}

// ------------------------------------------------------------------------------------------------
// ui_render_lists updates plot and upgrade rows using cached DOM writes.
// Pass `force = true` after startup, load, or purchases to ensure attributes match state.
ui_render_lists :: proc(force: bool) {
	u := &app.ui
	s := &app.sim
	ui_render_plots(u, s, force)
	ui_render_upgrades(u, s, force)
}
