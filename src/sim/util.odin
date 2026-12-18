package sim

// ------------------------------------------------------------------------------------------------
// is_finite rejects NaN and +/-Infinity so we don't have those nasty crashed anymore.
@(private)
is_finite :: proc(v: f64) -> bool {
	return abs(v) <= max(f64)
}

// ------------------------------------------------------------------------------------------------
// sanitize_non_neg coerces NaN, Infinity, or negative floats to 0.0.
@(private)
sanitize_non_neg :: proc(v: f64) -> f64 {
	return is_finite(v) ? max(0.0, v) : 0.0
}
