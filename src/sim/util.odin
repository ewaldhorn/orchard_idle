package sim

// ------------------------------------------------------------------------------------------------
// is_finite rejects NaN and +/-Infinity so we don't have those nasty crashed anymore.
@(private)
is_finite :: proc(v: f64) -> bool {
	return abs(v) <= max(f64)
}
