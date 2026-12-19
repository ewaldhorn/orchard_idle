#+build !js
// Unit tests for JSON serialization, deserialization.
//
// I try to test for
// - invalid inputs
// - timestamp rules
// - weird values
#+build !js
package sim

import "core:strings"
import "core:testing"

// ------------------------------------------------------------------------------------------------
// Set up a game, serialize it, them restore it and make sure the recalcs are accurate.
// Pretty much a happy days test, but good as a baseline
@(test)
test_save_roundtrip :: proc(t: ^testing.T) {
	src: Game_State
	init(&src)
	src.fruit = 432.5
	src.season_fruit = 123_456.0
	src.golden_seeds = 3.0
	src.season = 4
	src.plot_counts[.Berry_Bush] = 7
	src.plot_counts[.Greenhouse] = 2
	src.upgrades += {.Hand_Basket, .Rich_Compost}
	recalculate(&src)

	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)
	serialize_save_json(&src, &b, 987654.0)

	dst: Game_State
	ts, has_ts, ok := deserialize_save_json(&dst, strings.to_string(b))

	testing.expect(t, ok, "serialize to deserialize worked")
	testing.expect(t, has_ts && approx(ts, 987654.0), "timestamp correct")
	testing.expect(t, approx(dst.fruit, 432.5), "fruit correct")
	testing.expect(t, approx(dst.season_fruit, 123_456.0), "season fruit correct")
	testing.expect(t, approx(dst.golden_seeds, 3.0), "golden seeds correct")
	testing.expect(t, dst.season == 4, "season correct")
	testing.expect(t, dst.plot_counts[.Berry_Bush] == 7, "berry bush count correct")
	testing.expect(t, dst.plot_counts[.Greenhouse] == 2, "greenhouse count correct")
	testing.expect(t, .Hand_Basket in dst.upgrades && .Rich_Compost in dst.upgrades, "upgrades correct")
	testing.expect(t, approx(dst.fruit_per_sec, src.fruit_per_sec), "derived fruit_per_sec recalced and correct")
	testing.expect(t, approx(dst.fruit_per_click, src.fruit_per_click), "derived fruit_per_click recalced and correct")
}

// ------------------------------------------------------------------------------------------------
// Tests varies invalid or broken payloads to ensure it won't crash.
@(test)
test_save_rejects_invalid_json :: proc(t: ^testing.T) {
	dst: Game_State
	invalid_payloads := [?]string {
		"",
		"{broken",
		"[]",
		"123",
		"\"text\"",
	}

	for raw in invalid_payloads {
		_, _, ok := deserialize_save_json(&dst, raw)
		testing.expectf(t, !ok, "expected invalid payload %q to fail", raw)
	}
}

// ------------------------------------------------------------------------------------------------
// Verifies negative or inconsistent save values are sanitized.
@(test)
test_save_clamps_tampered_values :: proc(t: ^testing.T) {
	dst: Game_State

	_, _, ok := deserialize_save_json(&dst, "{\"fruit\":-50,\"season\":0,\"goldenSeeds\":3.9,\"plots\":[-3,2,0,0,0,99]}")
	testing.expect(t, ok, "tampered save parses safely")
	testing.expect(t, approx(dst.fruit, 0.0), "negative fruit clamped to 0")
	testing.expect(t, dst.season == 1, "season below 1 clamped to 1")
	testing.expect(t, approx(dst.golden_seeds, 3.0), "fractional goldenSeeds floored")
	testing.expect(t, dst.plot_counts[.Berry_Bush] == 0, "negative plot count clamped to 0")
	testing.expect(t, dst.plot_counts[.Apple_Tree] == 2, "valid plot count preserved")

	_, _, huge_ok := deserialize_save_json(&dst, "{\"fruit\":1e200,\"seasonFruit\":1e250,\"goldenSeeds\":1e30}")
	testing.expect(t, huge_ok, "oversized numbers parse safely")
	testing.expect(t, approx(dst.fruit, 1e100), "fruit clamped to 1e100")
	testing.expect(t, approx(dst.season_fruit, 1e100), "seasonFruit clamped to 1e100")
	testing.expect(t, approx(dst.golden_seeds, 1e12), "goldenSeeds clamped to 1e12")

	_, _, sync_ok := deserialize_save_json(&dst, "{\"fruit\":500,\"seasonFruit\":100}")
	testing.expect(t, sync_ok, "inconsistent seasonFruit parses")
	testing.expect(t, approx(dst.season_fruit, 500.0), "seasonFruit raised to match fruit")
}

// ------------------------------------------------------------------------------------------------
// Verifies timestamp validation and boolean representations in upgrades.
@(test)
test_save_timestamps_and_lenient_booleans :: proc(t: ^testing.T) {
	dst: Game_State

	_, has_missing_ts, ok_missing := deserialize_save_json(&dst, "{}")
	testing.expect(t, ok_missing && !has_missing_ts, "missing timestamp sets has_ts false")

	_, has_zero_ts, ok_zero := deserialize_save_json(&dst, "{\"timestamp\":0}")
	testing.expect(t, ok_zero && !has_zero_ts, "zero timestamp rejected")

	_, has_neg_ts, ok_neg := deserialize_save_json(&dst, "{\"timestamp\":-5}")
	testing.expect(t, ok_neg && !has_neg_ts, "negative timestamp rejected")

	ts, has_pos_ts, ok_pos := deserialize_save_json(&dst, "{\"timestamp\":42000,\"upgrades\":[true,1,1.0,\"true\"]}")
	testing.expect(t, ok_pos && has_pos_ts && approx(ts, 42000.0), "positive timestamp accepted")
	testing.expect(t, .Hand_Basket in dst.upgrades, "boolean true parsed")
	testing.expect(t, .Watering_Can in dst.upgrades, "integer 1 parsed")
	testing.expect(t, .Rich_Compost in dst.upgrades, "float 1.0 parsed")
	testing.expect(t, .Solar_Irrigation in dst.upgrades, "string true parsed")
}
