#+build !js
package sim

import "core:math"
import "core:testing"

// ------------------------------------------------------------------------------------------------
// So. Many. Crashes. Added extensive tests for this to make sure that all the things that have
// caused crashes during testing are covered.
@(test)
test_is_finite :: proc(t: ^testing.T) {
	Test_Case :: struct {
		name:     string,
		input:    f64,
		expected: bool,
	}

	// Helpers for raw IEEE 754 bit patterns
	from_bits :: proc(bits: u64) -> f64 {
		return transmute(f64)bits
	}

	cases := []Test_Case{
		// Good times values
		{"zero", 0.0, true},
		{"negative zero", -0.0, true},
		{"positive integer", 42.0, true},
		{"negative integer", -42.0, true},
		{"fractional", 3.141592653589793, true},

		// Finite boundaries
		{"max f64", max(f64), true},
		{"min f64", min(f64), true},
		{"smallest positive normal", from_bits(0x0010_0000_0000_0000), true},
		{"largest negative normal", from_bits(0x8010_0000_0000_0000), true},

		// Subnormals (denormals) are still finite
		{"smallest positive subnormal", from_bits(0x0000_0000_0000_0001), true},
		{"largest positive subnormal", from_bits(0x000f_ffff_ffff_ffff), true},
		{"smallest negative subnormal", from_bits(0x8000_0000_0000_0001), true},

		// Infinities (just edge cases)
		{"positive inf", math.inf_f64(1), false},
		{"negative inf", math.inf_f64(-1), false},
		{"overflow to +inf", max(f64) * 2.0, false},
		{"overflow to -inf", min(f64) * 2.0, false},

		// NaNs (got these of the net, never encountered them directly)
		{"quiet NaN", math.nan_f64(), false},
		{"negative quiet NaN", -math.nan_f64(), false},
		{"signaling NaN", from_bits(0x7ff0_0000_0000_0001), false},
		{"negative signaling NaN", from_bits(0xfff0_0000_0000_0001), false},
		{"NaN with payload", from_bits(0x7ff8_1234_5678_9abc), false},
		{"inf - inf NaN", math.inf_f64(1) - math.inf_f64(1), false},
	}

	for tc in cases {
		got := is_finite(tc.input)
		testing.expectf(
			t,
			got == tc.expected,
			"%s: is_finite(%v) [0x%016x] = %v, want %v",
			tc.name,
			tc.input,
			transmute(u64)tc.input,
			got,
			tc.expected,
		)
	}
}

// ------------------------------------------------------------------------------------------------
// Test that we can handle illegal numbers properly without crashing. If it's an illegal number
// expect 0.0 to be returned.
@(test)
test_sanitize_non_neg :: proc(t: ^testing.T) {
	Test_Case :: struct {
		name:     string,
		input:    f64,
		expected: f64,
	}

	cases := []Test_Case{
		{"positive",         42.5,             42.5},
		{"small positive",   1e-300,           1e-300},
		{"max f64",          math.F64_MAX,     math.F64_MAX},
		{"zero",             0.0,              0.0},
		{"negative zero",   -0.0,              0.0},
		{"negative",        -1.0,              0.0},
		{"min negative",    -math.F64_MAX,     0.0},
		{"pos infinity",     math.inf_f64(1),  0.0},
		{"neg infinity",     math.inf_f64(-1), 0.0},
		{"nan",              math.nan_f64(),   0.0},
	}

	for tc in cases {
		got := sanitize_non_neg(tc.input)
		testing.expectf(
			t,
			got == tc.expected,
			"%s: expected %v, got %v",
			tc.name, tc.expected, got,
		)
	}

	// Normalizing -0.0 to +0.0, `==` treats them as equal, check the sign bit explicitly
	neg_zero_res := sanitize_non_neg(-0.0)
	testing.expect(t, !math.sign_bit(neg_zero_res), "expected -0.0 to normalize to +0.0")
}

// ------------------------------------------------------------------------------------------------
// Comparing floats is a real PITA, but if we can get reasonably close, it's good enough for the
// game, so here I try to test some edge-cases just to make sure. These tests are based on
// research I did for a Go project, I can't remember where the values came from, but they seem
// to be sufficient to ensure that the values approximately equal within the tolerance range.
@(test)
test_approx_cases :: proc(t: ^testing.T) {
	Case :: struct {
		name: string,
		a, b: f64,
		eps:  f64,
		want: bool,
	}

	cases := []Case{
		// Default tolerance (1e-6)
		{"exact zero", 0.0, 0.0, 1e-6, true},
		{"negative zero vs zero", -0.0, 0.0, 1e-6, true},
		{"symmetric within eps", 1.0, 1.0 + 5e-7, 1e-6, true},
		{"symmetric reverse", 1.0 + 5e-7, 1.0, 1e-6, true},
		{"negative values within eps", -3.5, -3.5000005, 1e-6, true},
		{"outside default eps", 1.0, 1.0 + 2e-6, 1e-6, false},

		// Custom tolerances & boundaries
		{"exact boundary is inclusive", 1.0, 1.0 + 1e-3, 1e-3, true},
		{"just over custom eps", 1.0, 1.0 + 1e-3 + 1e-12, 1e-3, false},
		{"zero eps exact match", 2.25, 2.25, 0.0, true},
		{"zero eps mismatch", 2.25, 2.25 + 1e-15, 0.0, false},

		// IEEE-754 traps
		{"nan left", math.nan_f64(), 0.0, 1e-6, false},
		{"nan both", math.nan_f64(), math.nan_f64(), 1e-6, false},
		{"pos inf both", math.inf_f64(1), math.inf_f64(1), 1e-6, false},
		{"opposite infs", math.inf_f64(1), math.inf_f64(-1), 1e-6, false},
		{"inf vs finite", math.inf_f64(-1), -1e300, 1e-6, false},
	}

	for c in cases {
		got := approx(c.a, c.b, c.eps)
		testing.expect_value(t, got, c.want)
		if got != c.want {
			testing.expectf(
				t,
				false,
				"case %q: approx(%v, %v, eps=%v) = %v, want %v",
				c.name, c.a, c.b, c.eps, got, c.want,
			)
		}
	}
}
