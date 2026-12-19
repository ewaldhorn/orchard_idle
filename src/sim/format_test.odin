#+build !js
package sim

import "core:math"
import "core:testing"

// ------------------------------------------------------------------------------------------------
// Format_Case pairs one f64 input with the expected formatted string.
@(private)
Format_Case :: struct {
	input:    f64,
	expected: string,
}

// ------------------------------------------------------------------------------------------------
@(test)
test_buf_write_scaled_number :: proc(t: ^testing.T) {
	Test_Case :: struct {
		name:     string,
		input:    f64,
		expected: string,
	}

	cases := []Test_Case{
		// Good times tests
		{"exact thousand",        1_000,         "1.00K"},
		{"two decimals under 100", 12_340,       "12.34K"},
		{"one decimal at 100+",   150_500,       "150.5K"},
		{"millions",              2_500_000,     "2.50M"},

		// Edge case 1: rounds up across 100 (drops from 2 decimals to 1)
		{"round across 100",      99_996,        "100.0K"},

		// Edge case 2: rounds up across 1000 (bumps tier from K to M)
		{"round across 1000",     999_960,       "1.00M"},

		// Below 1000 (tier is clamped to 1)
		{"below thousand",        500,           "0.50K"},

		// Upper boundary: inside max tier ("Dc" = 10^33)
		{"max tier start",        1e33,      "1.00Dc"},
		{"max tier highest",      9.999e35,  "999.9Dc"},

		// Edge case 2 overflow: rounds from 999.96Dc -> 1000.0Dc, bumps past max tier
		{"rounds past max tier",  9.9996e35, "1.00e+36"},

		// Direct overflow: tier starts at 12 (>= len(NUMBER_SUFFIXES))
		{"exceeds suffixes",      1e36,      "1.00e+36"},
		{"far beyond suffixes",   1.234e45,  "1.23e+45"},
	}

	for tc in cases {
		// Buf_Writer doesn't own the memory, we need to give it a buffer
		backing: [64]u8
		w := Buf_Writer{buf = backing[:]}

		buf_write_scaled_number(&w, tc.input)
		got := buf_to_string(&w)

		testing.expectf(
			t,
			got == tc.expected,
			"[%s] input=%v: expected %q, got %q",
			tc.name, tc.input, tc.expected, got,
		)
	}
}

// ------------------------------------------------------------------------------------------------
// Verifies format_number on zero, negative, non finite, and unscaled values (< 1000)
@(test)
test_format_number_small_and_zero :: proc(t: ^testing.T) {
	cases := [?]Format_Case {
		{0.0, "0"},
		{-0.0, "0"},
		{0.04, "0"},
		{-0.04, "0"},
		{1.0, "1"},
		{42.0, "42"},
		{12.5, "12.5"},
		{-12.5, "-12.5"},
		{10.000000000000002, "10"},
		{1.02, "1"},
		{1.05, "1.1"},
		{999.94, "999.9"},
		{999.95, "1.00K"},
		// just for giggles, slap some known bad apples in
		{math.nan_f64(), "0"},
		{math.inf_f64(1), "0"},
		{math.inf_f64(-1), "0"},
	}

	buf: [64]u8
	for c in cases {
		got := format_number(c.input, buf[:])
		testing.expectf(t, got == c.expected, "format_number(%v): got %q, want %q", c.input, got, c.expected)
	}
}

// ------------------------------------------------------------------------------------------------
// Verifies every short scale suffix ("K" through "Dc"), precision adjustments, rollovers into next
// tier or scientific notation when out of tiers.
@(test)
test_format_number_tiers_and_rollovers :: proc(t: ^testing.T) {
	cases := [?]Format_Case {
		{1e3, "1.00K"},
		{1e6, "1.00M"},
		{1e9, "1.00B"},
		{1e12, "1.00T"},
		{1e15, "1.00Qa"},
		{1e18, "1.00Qi"},
		{1e21, "1.00Sx"},
		{1e24, "1.00Sp"},
		{1e27, "1.00Oc"},
		{1e30, "1.00No"},
		{1e33, "1.00Dc"},
		{99_999.0, "100.0K"},
		{100_000.0, "100.0K"},
		{999_999.0, "1.00M"},
		// out of tiers, what happens?
		{1e36, "1.00e+36"},
		{999.99e33, "1.00e+36"},
	}

	buf: [64]u8
	for c in cases {
		got := format_number(c.input, buf[:])
		testing.expectf(t, got == c.expected, "format_number(%v): got %q, want %q", c.input, got, c.expected)
	}
}

// ------------------------------------------------------------------------------------------------
// What happens when the buffer is too small? Crash or does it handle it alright? Ask me why
// this test exists...
@(test)
test_format_number_buffer_truncation :: proc(t: ^testing.T) {
	empty_buf: [0]u8
	testing.expect_value(t, format_number(1_250.0, empty_buf[:]), "")

	tiny_buf: [2]u8
	testing.expect_value(t, format_number(1_250.0, tiny_buf[:]), "1.")

	short_buf: [4]u8
	testing.expect_value(t, format_number(1_250.0, short_buf[:]), "1.25")
}

// ------------------------------------------------------------------------------------------------
// Test format_rate to make sure it formats or delegates as needed.
@(test)
test_format_rate :: proc(t: ^testing.T) {
	cases := [?]Format_Case {
		{0.0, "0.0"},
		{-5.0, "0.0"},
		{math.nan_f64(), "0.0"},
		{math.inf_f64(1), "0.0"},
		{0.5, "0.5"},
		{4.0, "4.0"},
		{25.0, "25.0"},
		{99.94, "99.9"},
		{99.96, "100"},
		{160.0, "160"},
		{1_250.0, "1.25K"},
	}

	buf: [64]u8
	for c in cases {
		got := format_rate(c.input, buf[:])
		testing.expectf(t, got == c.expected, "format_rate(%v): got %q, want %q", c.input, got, c.expected)
	}
}

// ------------------------------------------------------------------------------------------------
// Test format_duration for valid and invalid inputs, check that 60 seconds become 1 minute etc.
@(test)
test_format_duration :: proc(t: ^testing.T) {
	cases := [?]Format_Case {
		{0.0, "0 seconds"},
		{-10.0, "0 seconds"},
		{math.nan_f64(), "0 seconds"},
		{math.inf_f64(1), "0 seconds"},
		{0.5, "0 seconds"},
		{1.0, "1 second"},
		{1.9, "1 second"},
		{45.0, "45 seconds"},
		{59.9, "59 seconds"},
		{60.0, "1 minute"},
		{120.0, "2 minutes"},
		{3600.0, "1 hour"},
		{4500.0, "1 hour 15m"},
		{7200.0, "2 hours"},
		{7380.0, "2 hours 3m"},
	}

	buf: [64]u8
	for c in cases {
		got := format_duration(c.input, buf[:])
		testing.expectf(t, got == c.expected, "format_duration(%v): got %q, want %q", c.input, got, c.expected)
	}

	huge := format_duration(1e30, buf[:])
	testing.expect(t, len(huge) > 0, "huge duration formats cleanly without trapping")
}
