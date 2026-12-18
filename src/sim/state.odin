// Stores the game simulation state, handles the economy, prestige, offline catchup calculations.
//
// All procs take a pointer to the game state struct, the idea being that there's no global state
// and that it's easier to test them and there's no dependence on sequence etc. Well, sort of, I
// did try to keep it as clean as possible, though there is room for improvement.
package sim

import "core:math"

// ------------------------------------------------------------------------------------------------
// Game_State holds the well, you won't believe me, game state.
Game_State :: struct {
	fruit:           f64,                 // Current Fruit balance.
	season_fruit:    f64,                 // Total Fruit earned during the season.
	golden_seeds:    f64,                 // Prestige currency.
	season:          int,                 // Current season counter.
	plot_counts:     [Plot_Id]int,        // Owned count for each plot type.
	upgrades:        bit_set[Upgrade_Id], // Upgrades unlocked this season.
	last_time_ms:    f64,                 // Timestamp (ms) of the last simulated frame.
	fruit_per_sec:   f64,                 // Combined passive harvest rate across all plots.
	fruit_per_click: f64,                 // Fruit awarded per Pick Fruit click.
}

// ------------------------------------------------------------------------------------------------
// init initializes a fresh Season 1 state at timestamp `now_ms` and refreshes derived rates.
init :: proc(s: ^Game_State, now_ms: f64 = 0) {
	s^ = Game_State {
		season       = 1,
		last_time_ms = now_ms,
	}
	recalculate(s)
}

// ------------------------------------------------------------------------------------------------
// reset wipes all progress (including Golden Seeds and Season count), starts a fresh game.
reset :: proc(s: ^Game_State, now_ms: f64 = 0) {
	init(s, now_ms)
}

// ------------------------------------------------------------------------------------------------
// sync_time aligns `last_time_ms` to `now_ms` without advancing production (used after pause/load).
sync_time :: proc(s: ^Game_State, now_ms: f64) {
	s.last_time_ms = now_ms
}

// ------------------------------------------------------------------------------------------------
// prestige_multiplier returns the output multiplier from owned Golden Seeds you have acquired.
// For example, 4 seeds yield 1.0 + 4 * 0.25 = 2.0x output. (25% per seed)
prestige_multiplier :: proc(s: ^Game_State) -> f64 {
	return 1.0 + s.golden_seeds * SEED_BONUS_PER_UNIT
}

// ------------------------------------------------------------------------------------------------
// plot_cost returns the fruit cost of the next plot of the specified type.
plot_cost :: proc(s: ^Game_State, id: Plot_Id) -> f64 {
	base := PLOT_DEFS[id].base_cost
	owned := f64(max(0, s.plot_counts[id]))
	return math.ceil(base * math.pow(PLOT_COST_GROWTH, owned))
}

// ------------------------------------------------------------------------------------------------
// plot_unit_rate applies upgrades and Golden Seeds before calculating how much fruit this plot
// generates per second. Upgrades stack, so everything is checked.
plot_unit_rate :: proc(s: ^Game_State, id: Plot_Id) -> f64 {
	rate := PLOT_DEFS[id].base_rate
	if .Watering_Can in s.upgrades && (id == .Berry_Bush || id == .Apple_Tree) {
		rate *= 2.0
	}
	if .Rich_Compost in s.upgrades {
		rate *= 2.0
	}
	if .Solar_Irrigation in s.upgrades {
		rate *= 2.0
	}
	return rate * prestige_multiplier(s)
}

// ------------------------------------------------------------------------------------------------
// recalculate recalculates fruit_per_sec and fruit_per_click values.
recalculate :: proc(s: ^Game_State) {
	total_rate := 0.0

	for id in Plot_Id {
		count := max(0, s.plot_counts[id])
		if count > 0 {
			// add the total of each plot type up
			total_rate += plot_unit_rate(s, id) * f64(count)
		}
	}

	// this is the passive fruit income per second
	s.fruit_per_sec = total_rate

	// do we have any upgrades for the manual harvesting process?
	click_mult := (.Hand_Basket in s.upgrades) ? 2.0 : 1.0
	click_val := BASE_CLICK_FRUIT * click_mult * prestige_multiplier(s)

	// irrigation also affects active income, not just passive
	if .Solar_Irrigation in s.upgrades {
		click_val += total_rate * 0.05
	}

	// this is the active fruit income per click
	s.fruit_per_click = click_val
}

// ------------------------------------------------------------------------------------------------
// pick_fruit applies one manual click, adding fruit_per_click to fruit and season_fruit.
pick_fruit :: proc(s: ^Game_State) -> f64 {
	gained := s.fruit_per_click
	s.fruit += gained
	s.season_fruit += gained
	return gained
}

// ------------------------------------------------------------------------------------------------
// can_buy_plot checks if the player can afford the next plot of the specified type.
can_buy_plot :: proc(s: ^Game_State, id: Plot_Id) -> bool {
	cost := plot_cost(s, id)
	return is_finite(cost) && s.fruit >= cost
}

// ------------------------------------------------------------------------------------------------
// buy_plot buys on of the specified plot types, if the player has the fruit, of course, and then,
// after buying the plot, recalcs the fruit active and passive values.
buy_plot :: proc(s: ^Game_State, id: Plot_Id) -> bool {
	if !can_buy_plot(s, id) {
		// can't afford it, nothing to do
		return false
	}

	s.fruit -= plot_cost(s, id)
	s.plot_counts[id] += 1
	recalculate(s)
	return true
}

// ------------------------------------------------------------------------------------------------
// can_buy_upgrade checks if the upgrade is affordable and hasn't been bought yet.
can_buy_upgrade :: proc(s: ^Game_State, id: Upgrade_Id) -> bool {
	return (id not_in s.upgrades) && s.fruit >= UPGRADE_DEFS[id].cost
}

// ------------------------------------------------------------------------------------------------
// buy_upgrade buys the specified upgrade, if it's not already owned and if it is affordable. After
// buying, recalcs values.
buy_upgrade :: proc(s: ^Game_State, id: Upgrade_Id) -> bool {
	if !can_buy_upgrade(s, id) {
		return false
	}
	s.fruit -= UPGRADE_DEFS[id].cost
	s.upgrades += {id}
	recalculate(s)
	return true
}

// ------------------------------------------------------------------------------------------------
// pending_golden_seeds computes seeds earned on prestige using floor(sqrt(season_fruit / 100K)).
// Adds a tiny buffer (0.000000001) to protect against floating-point rounding bugs.
// For example, if a division and square root should equal exactly 2.0 but floating-point math
// produces 1.9999999999999998, adding 1e-9 nudges it over 2.0 so floor doesn't wrongly knock it
// down to 1. Took a rather long time to fix this.
pending_golden_seeds :: proc(s: ^Game_State) -> f64 {
	if s.season_fruit < PRESTIGE_THRESHOLD {
		return 0.0
	}
	return math.floor(math.sqrt(s.season_fruit / PRESTIGE_THRESHOLD) + 1e-9)
}

// ------------------------------------------------------------------------------------------------
// next_seed_threshold returns the total fruit for the season needed to reach the next Golden Seed.
next_seed_threshold :: proc(s: ^Game_State) -> f64 {
	next := pending_golden_seeds(s) + 1.0
	return next * next * PRESTIGE_THRESHOLD
}

// ------------------------------------------------------------------------------------------------
// next_seed_progress returns normalized [0.0, 1.0] progress toward the next Golden Seed.
next_seed_progress :: proc(s: ^Game_State) -> f64 {
	pending := pending_golden_seeds(s)
	prev := pending * pending * PRESTIGE_THRESHOLD
	next := (pending + 1.0) * (pending + 1.0) * PRESTIGE_THRESHOLD
	span := next - prev
	if !is_finite(s.season_fruit) || span <= 0.0 {
		return 0.0
	}
	return clamp((s.season_fruit - prev) / span, 0.0, 1.0)
}

// ------------------------------------------------------------------------------------------------
// start_new_season claims pending Golden Seeds, resets seasonal fruit, plots, and upgrades.
start_new_season :: proc(s: ^Game_State, now_ms: f64 = 0) -> bool {
	pending := pending_golden_seeds(s)
	if pending < 1.0 {
		// can't start a new season with no golden seeds pending
		return false
	}

	s.golden_seeds += pending
	s.season += 1
	s.fruit = 0.0
	s.season_fruit = 0.0
	s.plot_counts = {}
	s.upgrades = {}
	s.last_time_ms = now_ms
	recalculate(s)
	return true
}

// ------------------------------------------------------------------------------------------------
// tick advances fruit and season_fruit by `dt` seconds of passive harvest.
tick :: proc(s: ^Game_State, dt: f64) {
	if !is_finite(dt) || dt <= 0.0 || s.fruit_per_sec <= 0.0 {
		// not a valid dt, do nothing
		return
	}
	gained := s.fruit_per_sec * dt
	s.fruit += gained
	s.season_fruit += gained
}

// ------------------------------------------------------------------------------------------------
// frame advances simulation time from `last_time_ms` to `now_ms`, clamped to MAX_TICK_DT.
// catch up if we fell behind due to tab switches etc.
frame :: proc(s: ^Game_State, now_ms: f64) {
	if !is_finite(now_ms) {
		return
	}

	dt := clamp((now_ms - s.last_time_ms) / 1000.0, 0.0, MAX_TICK_DT)
	s.last_time_ms = now_ms
	tick(s, dt)
}

// ------------------------------------------------------------------------------------------------
// simulate_offline replays up to MAX_OFFLINE_SECONDS of passive production and syncs `last_time_ms`.
// Used to catch up when we've been offline for a fair while, like when the tab was closed or
// something similar. Only allow up to 24 hours of offline play.
simulate_offline :: proc(s: ^Game_State, elapsed_sec: f64, now_ms: f64 = 0) -> f64 {
	if !is_finite(elapsed_sec) || elapsed_sec <= 0.0 {
		s.last_time_ms = now_ms
		return 0.0
	}
	duration := clamp(elapsed_sec, 0.0, MAX_OFFLINE_SECONDS)
	gained := s.fruit_per_sec * duration
	if gained > 0.0 {
		s.fruit += gained
		s.season_fruit += gained
	}
	s.last_time_ms = now_ms
	return gained
}
