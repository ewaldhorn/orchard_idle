// WebAssembly host for Orchard Idle.
//
// Caps rendering to 20 FPS and handles the game loop, save loop etc.
//
// Pauses the game when hidden and attempts to fast-forward through time when you return, either
// from pausing or quitting altogether. This part needs some rethinking, but it seems to be working
// alright for now. It does feel like 24 hours of catchup is a bit excessive. I'll revisit game
// balance sometime in the future once the foundations are stable.
package game

import "../dom"
import "../sim"
import "base:runtime"
import "core:strings"
import "core:time"

// ------------------------------------------------------------------------------------------------
// Browser localStorage key for persisted JSON save data.
SAVE_KEY :: "odin_idle_save_v1"

// ------------------------------------------------------------------------------------------------
// App_State contains the game state, UI handles and important times.
App_State :: struct {
	sim:              sim.Game_State, // Game state.
	ui:               Ui_State, // DOM handles and last render state.
	is_paused:        bool, // Is the browser tab hidden or inactive.

	// Timestamps used to figure out sleep or offline events.
	last_hidden_ms:   f64,
	last_wall_ms:     f64,

	// Timestamps in ms from performance.now used to control FPS etc.
	last_frame_ms:    f64,
	last_list_ms:     f64,
	last_autosave_ms: f64,
}

// ------------------------------------------------------------------------------------------------
// Global application state.
app: App_State

// ------------------------------------------------------------------------------------------------
// Static buffer for reading localStorage JSON. Doubt we'll go over this size soon.
@(private)
load_buf: [16384]u8

// ------------------------------------------------------------------------------------------------
// unix_now_ms returns time in milliseconds since the Unix epoch for save timestamps.
unix_now_ms :: proc() -> f64 {
	return f64(time.time_to_unix_nano(time.now())) / 1_000_000.0
}

// ------------------------------------------------------------------------------------------------
// save_game writes `app.sim` to localStorage and can flash the Save label.
save_game :: proc(show_saved: bool) {
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	sim.serialize_save_json(&app.sim, &b, unix_now_ms())
	dom.local_storage_set_item(SAVE_KEY, strings.to_string(b))

	if show_saved {
		ui_flash_saved(dom.now())
	}
}

// ------------------------------------------------------------------------------------------------
// load_game restores a saved game, aligns simulation time to `now` and fast-forwards offline
// production if needed. You need to have had at least 2 seconds between a save and a load.
load_game :: proc(now: f64) {
	raw, has := dom.local_storage_get_item_into(SAVE_KEY, load_buf[:])
	if !has || len(raw) == 0 {
		return
	}

	ts, has_ts, ok := sim.deserialize_save_json(&app.sim, raw)
	if !ok {
		return
	}

	sim.sync_time(&app.sim, now)

	if has_ts {
		elapsed_sec := (unix_now_ms() - ts) / 1000.0
		if elapsed_sec > 2.0 {
			gained := sim.simulate_offline(&app.sim, elapsed_sec, now)
			if elapsed_sec > 10.0 && gained > 0.1 {
				ui_show_offline(
					min(elapsed_sec, sim.MAX_OFFLINE_SECONDS),
					gained,
					elapsed_sec > sim.MAX_OFFLINE_SECONDS,
				)
			}
			save_game(false)
		}
	}
}

// ------------------------------------------------------------------------------------------------
// app_main sets up the DOM bridge, loads saved progress if there's any, registers lifecycle events
// and starts the requestAnimationFrame loop. Called by bridge.js after the binary is loaded.
@(export)
app_main :: proc "c" () {
	context = runtime.default_context() // "c" style so we have to add context ourselves

	dom.init()
	sim.init(&app.sim, dom.now())

	ui_init()
	now := dom.now()
	sim.sync_time(&app.sim, now)
	load_game(now)
	ui_refresh_all()

	app.last_frame_ms = now
	app.last_list_ms = now
	app.last_autosave_ms = now
	app.last_wall_ms = unix_now_ms()

	dom.add_event_listener(dom.document, "visibilitychange", CB_VISIBILITY)
	dom.add_event_listener(dom.window, "beforeunload", CB_BEFORE_UNLOAD)
	dom.add_event_listener(dom.window, "pagehide", CB_BEFORE_UNLOAD)

	// games loading in inactive tabs actually do start, that's a meh bug
	if is_document_hidden() {
		app.is_paused = true
		app.last_hidden_ms = app.last_wall_ms
	} else {
		dom.start_animation_loop(CB_FRAME)
	}
}

// ------------------------------------------------------------------------------------------------
// app_invoke_callback handles any callbacks to a particular event handler from JavaScript.
@(export)
app_invoke_callback :: proc "c" (id: u32) {
	context = runtime.default_context()

	switch id {
	case CB_FRAME:
		frame()
	case CB_VISIBILITY:
		on_visibility_change()
	case CB_BEFORE_UNLOAD:
		save_game(false)
	case:
		ui_on_callback(id)
	}
}

// ------------------------------------------------------------------------------------------------
// frame steps the game forward, as requested by requestAnimationFrame.
//
// If less than 48ms have elapsed since the last frame, don't bother to do anything, we don't really
// need to run at max speed and there are no animations to consider anyway.
//
// We update the lists every 100ms and perform an autosave every 5000. If we detect that there's been
// a long time between frames, like more than 10 seconds, we fast-forward production to catch up.
@(private)
frame :: proc() {
	if app.is_paused {
		return
	}

	now := dom.now()
	if now - app.last_frame_ms < 48.0 {
		return
	}
	app.last_frame_ms = now

	wall_now := unix_now_ms()
	wall_elapsed_sec := (wall_now - app.last_wall_ms) / 1000.0
	app.last_wall_ms = wall_now
	if wall_elapsed_sec > 10.0 {
		gained := sim.simulate_offline(&app.sim, wall_elapsed_sec, now)
		if gained > 0.1 {
			ui_show_offline(
				min(wall_elapsed_sec, sim.MAX_OFFLINE_SECONDS),
				gained,
				wall_elapsed_sec > sim.MAX_OFFLINE_SECONDS,
			)
		}
		save_game(false)
		app.last_autosave_ms = now
		app.last_list_ms = now
		ui_refresh_all()
		return
	}

	sim.frame(&app.sim, now)
	ui_render_stats(now)

	if now - app.last_list_ms >= 100.0 {
		app.last_list_ms = now
		ui_render_lists(false)
	}

	if now - app.last_autosave_ms >= 5000.0 {
		app.last_autosave_ms = now
		save_game(false)
	}
}

// ------------------------------------------------------------------------------------------------
// is_document_hidden copies visibilityState out of dom.scratch and reports whether it is hidden.
@(private)
is_document_hidden :: proc() -> bool {
	// Copy immediately out of dom.scratch before any other dom.get() call.
	// Otherwise we might miss the message. Ask me how I know.
	vis_buf: [16]u8
	vis_str := dom.get(dom.document, "visibilityState")
	n := min(len(vis_str), len(vis_buf))
	copy(vis_buf[:n], vis_str[:n])
	return string(vis_buf[:n]) == "hidden"
}

// ------------------------------------------------------------------------------------------------
// on_visibility_change pauses the animation loop and saves when the tab hides, then fast-fowards
// production and start rendering when the tab goes active again.
@(private)
on_visibility_change :: proc() {
	if is_document_hidden() {
		if !app.is_paused {
			app.is_paused = true
			app.last_hidden_ms = unix_now_ms()
			app.last_wall_ms = app.last_hidden_ms
		}
		dom.stop_animation_loop(CB_FRAME)
		save_game(false)
		return
	}

	if app.is_paused {
		now := dom.now()
		wall_now := unix_now_ms()
		elapsed_sec := (wall_now - app.last_hidden_ms) / 1000.0
		app.last_wall_ms = wall_now
		if elapsed_sec > 2.0 {
			gained := sim.simulate_offline(&app.sim, elapsed_sec, now)
			if elapsed_sec > 10.0 && gained > 0.1 {
				ui_show_offline(
					min(elapsed_sec, sim.MAX_OFFLINE_SECONDS),
					gained,
					elapsed_sec > sim.MAX_OFFLINE_SECONDS,
				)
			}
			save_game(false)
			app.last_autosave_ms = now
		} else if elapsed_sec > 0.05 {
			sim.tick(&app.sim, elapsed_sec)
		}

		sim.sync_time(&app.sim, now)
		app.is_paused = false
		app.last_frame_ms = 0.0
		app.last_list_ms = 0.0
		ui_refresh_all()
		dom.start_animation_loop(CB_FRAME)
	}
}
