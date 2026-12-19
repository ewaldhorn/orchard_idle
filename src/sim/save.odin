// Compact JSON save serialization and sanitized deserialization.
package sim

import "core:encoding/json"
import "core:math"
import "core:strconv"
import "core:strings"

// ------------------------------------------------------------------------------------------------
// Schema version written to save files for future migration checks.
SAVE_VERSION :: 1

// ------------------------------------------------------------------------------------------------
// write_json_float_value writes a JSON number, using integer format for numbers below 1e15 and
// general floating point notation otherwise.
@(private)
write_json_float_value :: proc(b: ^strings.Builder, v: f64) {
	if !is_finite(v) {
		strings.write_string(b, "0")
		return
	}

	if v == math.floor(v) && abs(v) < 1e15 {
		strings.write_i64(b, i64(v))
		return
	}

	tmp: [64]u8
	strings.write_string(b, strconv.write_float(tmp[:], v, 'g', 15, 64, {}))
}

// ------------------------------------------------------------------------------------------------
// write_json_number_field appends a comma prefixed `"key":number` property.
@(private)
write_json_number_field :: proc(b: ^strings.Builder, key: string, v: f64) {
	strings.write_string(b, ",\"")
	strings.write_string(b, key)
	strings.write_string(b, "\":")
	write_json_float_value(b, v)
}

// ------------------------------------------------------------------------------------------------
// write_json_int_field appends a comma prefixed `"key":integer` property.
@(private)
write_json_int_field :: proc(b: ^strings.Builder, key: string, v: i64) {
	strings.write_string(b, ",\"")
	strings.write_string(b, key)
	strings.write_string(b, "\":")
	strings.write_i64(b, v)
}

// ------------------------------------------------------------------------------------------------
// serialize_save_json writes game data in JSON to the builder `b`.
serialize_save_json :: proc(s: ^Game_State, b: ^strings.Builder, timestamp_ms: f64) {
	strings.write_string(b, "{\"version\":")
	strings.write_i64(b, SAVE_VERSION)
	write_json_number_field(b, "timestamp", timestamp_ms)
	write_json_number_field(b, "fruit", s.fruit)
	write_json_number_field(b, "seasonFruit", s.season_fruit)
	write_json_number_field(b, "goldenSeeds", s.golden_seeds)
	write_json_int_field(b, "season", i64(s.season))

	strings.write_string(b, ",\"plots\":[")
	for id, idx in Plot_Id {
		if idx > 0 {
			strings.write_byte(b, ',')
		}
		strings.write_i64(b, i64(s.plot_counts[id]))
	}

	strings.write_string(b, "],\"upgrades\":[")
	for id, idx in Upgrade_Id {
		if idx > 0 {
			strings.write_byte(b, ',')
		}
		strings.write_string(b, (id in s.upgrades) ? "true" : "false")
	}
	strings.write_string(b, "]}")
}

// ------------------------------------------------------------------------------------------------
// deserialize_save_json parses JSON into `s` and returns whether parsing succeeded with any valid
// save timestamp for offline catchup.
//
// Out of range values are clamped:
// 	fruit and seasonFruit to 1e100,
//  goldenSeeds to 1e12,
//  season >= 1,
//  season_fruit is set to fruit if needed
//
// Recalculates derived rates after load.
//
// The parsed JSON tree is freed via `defer json.destroy_value(val)`.  I'm still not entirely sure
// I have trapped all the leaks, it seems fine, but this gave me a bit of a challenge, to be honest.
deserialize_save_json :: proc(s: ^Game_State, raw: string) -> (timestamp_ms: f64, has_ts: bool, ok: bool) {
	if len(raw) == 0 {
		return 0, false, false
	}

	val, err := json.parse_string(raw, json.DEFAULT_SPECIFICATION, true)
	defer json.destroy_value(val)
	if err != .None {
		return 0, false, false
	}

	root, is_obj := val.(json.Object)
	if !is_obj {
		return 0, false, false
	}

	init(s)

	if v, has := json_object_get_f64(root, "fruit"); has {
		s.fruit = min(1e100, sanitize_non_neg(v))
	}
	if v, has := json_object_get_f64(root, "seasonFruit"); has {
		s.season_fruit = min(1e100, sanitize_non_neg(v))
	}
	if v, has := json_object_get_f64(root, "goldenSeeds"); has {
		s.golden_seeds = min(1e12, math.floor(sanitize_non_neg(v)))
	}
	if v, has := json_object_get_f64(root, "season"); has {
		s.season = clamp_f64_to_int(v, 1, 1_000_000)
	}

	if plots, has := root["plots"].(json.Array); has {
		for item, idx in plots {
			if idx >= len(Plot_Id) {
				break
			}
			if c, cok := json_value_as_f64(item); cok {
				s.plot_counts[Plot_Id(idx)] = clamp_f64_to_int(c, 0, 1_000_000_000)
			}
		}
	}

	if ups, has := root["upgrades"].(json.Array); has {
		for item, idx in ups {
			if idx >= len(Upgrade_Id) {
				break
			}
			if json_value_as_bool(item) {
				s.upgrades += {Upgrade_Id(idx)}
			}
		}
	}

	s.season_fruit = max(s.season_fruit, s.fruit)
	recalculate(s)

	ts, ts_ok := json_object_get_f64(root, "timestamp")
	return ts, ts_ok && is_finite(ts) && ts > 0.0, true
}

// ------------------------------------------------------------------------------------------------
// clamp_f64_to_int truncates `v` and clamps it into `[lo, hi]` before converting to int.
@(private)
clamp_f64_to_int :: proc(v: f64, lo, hi: i64) -> int {
	if !is_finite(v) {
		return int(lo)
	}
	t := math.trunc(v)
	if t <= f64(lo) {
		return int(lo)
	}
	if t >= f64(hi) {
		return int(hi)
	}
	return int(i64(t))
}

// ------------------------------------------------------------------------------------------------
// json_value_as_f64 extracts a numeric JSON integer or float as f64.
// The #partial property in Odin is pretty handy!
@(private)
json_value_as_f64 :: proc(v: json.Value) -> (f64, bool) {
	#partial switch t in v {
	case json.Integer:
		return f64(t), true
	case json.Float:
		return t, true
	}
	return 0.0, false
}

// ------------------------------------------------------------------------------------------------
// json_value_as_bool converts booleans, 1/0 numbers, or "true" strings into bool.
@(private)
json_value_as_bool :: proc(v: json.Value) -> bool {
	#partial switch t in v {
	case json.Boolean:
		return t
	case json.Integer:
		return t == 1
	case json.Float:
		return t == 1.0
	case json.String:
		return t == "true"
	}
	return false
}

// ------------------------------------------------------------------------------------------------
// json_object_get_f64 looks up `key` in a JSON object and returns its numeric value if present,
// otherwise returns 0.0 and a false bool to show it wasn't found.
@(private)
json_object_get_f64 :: proc(o: json.Object, key: string) -> (f64, bool) {
	if v, ok := o[key]; ok {
		return json_value_as_f64(v)
	}
	return 0.0, false
}
