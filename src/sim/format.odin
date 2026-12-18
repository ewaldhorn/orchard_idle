// Display formatters for fruit counts, rates, and durations etc.
// Procs write into a caller supplied byte slices, so there's no allocations happening in here,
// the caller owns and manages the memory. I find this simpler to work with and reason about.
package sim

import "core:math"
import "core:strconv"

// ------------------------------------------------------------------------------------------------
// Short scale magnitude suffixes where values beyond "Dc" fall back to scientific notation
// such as "1.00e+40".
// Stored in the binary's read-only data section (.rodata), it's like 'static const' in C.
@(rodata)
NUMBER_SUFFIXES := [?]string {
	"",   // 10^0  (Ones, rendered unscaled below 1,000)
	"K",  // 10^3  (Thousand)
	"M",  // 10^6  (Million)
	"B",  // 10^9  (Billion)
	"T",  // 10^12 (Trillion)
	"Qa", // 10^15 (Quadrillion)
	"Qi", // 10^18 (Quintillion)
	"Sx", // 10^21 (Sextillion)
	"Sp", // 10^24 (Septillion)
	"Oc", // 10^27 (Octillion)
	"No", // 10^30 (Nonillion)
	"Dc", // 10^33 (Decillion)
}

// ------------------------------------------------------------------------------------------------
// Buf_Writer helps keep track of the buffer size and how much room we have left.
@(private)
Buf_Writer :: struct {
	buf: []u8,
	pos: int,
}

// ------------------------------------------------------------------------------------------------
// buf_write_string copies as much of `s` as fits into `w.buf` and advances `w.pos`. If we don't
// have room left, do nothing.
@(private)
buf_write_string :: proc(w: ^Buf_Writer, s: string) {
	if w.pos >= len(w.buf) {
		return
	}
	n := min(len(s), len(w.buf) - w.pos)
	copy(w.buf[w.pos:w.pos + n], s[:n])
	w.pos += n
}

// ------------------------------------------------------------------------------------------------
// buf_write_float formats `val` on the stack using `fmt_char` ('f' or 'e') and `precision` decimals.
@(private)
buf_write_float :: proc(w: ^Buf_Writer, val: f64, fmt_char: byte, precision: int) {
	tmp: [64]u8
	buf_write_string(w, strconv.write_float(tmp[:], val, fmt_char, precision, 64, {}))
}

// ------------------------------------------------------------------------------------------------
// buf_write_int formats a signed i64 integer into `w`, assumes base 10.
@(private)
buf_write_int :: proc(w: ^Buf_Writer, val: i64) {
	tmp: [32]u8
	buf_write_string(w, strconv.write_int(tmp[:], val, 10))
}

// ------------------------------------------------------------------------------------------------
// buf_to_string returns a string built from the bytes in the buffer.
@(private)
buf_to_string :: proc(w: ^Buf_Writer) -> string {
	return string(w.buf[:w.pos])
}

// ------------------------------------------------------------------------------------------------
// buf_write_scaled_number writes a number over 999 into the scaled version, and falls back
// to scientific notation when there are no more scales available.
//
// It tries to scale UP, so 99 999 becomes 100.0k, instead of 99.999k. I think it looks neater,
// even though it's not entirely accurate. But for the game, it's close enough and makes for a
// better UI look and feel.
@(private)
buf_write_scaled_number :: proc(w: ^Buf_Writer, val: f64) {
	// let's find out what scale tier this number goes into
	// log10 counts how many powers of 10 a number is
	// we then group it into chunks of 3, so thousand gives 1, billion gives 3, which just so
	// happens to align with the NUMBER_SUFFIXES array... Weird...
	tier := max(1, int(math.floor(math.log10(max(1.0, val)) / 3.0))) // sneaky 0 or - numbers guard
	if tier >= len(NUMBER_SUFFIXES) {
		// out of scale tiers, so just scientific notation this instead
		buf_write_float(w, val, 'e', 2)
		return
	}

	// ok let's scale the number between 1.0 and 999.999
	scaled := val / math.pow(10.0, f64(tier * 3))

	// how many decimals do we need?
	// this way we keep the text width from fluctuating crazily
	prec := scaled >= 100.0 ? 1 : 2

	// could cross 100, which means precision must be 1 not 2
	if prec == 2 && math.round(scaled * 100.0) / 100.0 >= 100.0 {
		// if rounding changed the number, fix precision
		prec = 1
	}

	// could cross 1000, so we need another edge-case
	pow10_prec := prec == 1 ? 10.0 : 100.0
	if math.round(scaled * pow10_prec) / pow10_prec >= 1000.0 {
		tier += 1
		if tier >= len(NUMBER_SUFFIXES) {
			// went beyond the last scale, back to scientific notation
			buf_write_float(w, val, 'e', 2)
			return
		}
		scaled = 1.0
		prec = 2
	}

	// now write the number and the scale
	buf_write_float(w, scaled, 'f', prec)
	buf_write_string(w, NUMBER_SUFFIXES[tier])
}

// ------------------------------------------------------------------------------------------------
// format_number formats counts and costs into `buf` where:
// * Near zero render as "0".
// * Values below 999.95 snap to integers.
// * Larger values scale into short scale tiers ("1.00K", "100.0K", "2.50M").
format_number :: proc(amount: f64, buf: []u8) -> string {
	w := Buf_Writer{buf = buf}
	if !is_finite(amount) || abs(amount) < 0.05 {
		buf_write_string(&w, "0")
		return buf_to_string(&w)
	}

	val := amount
	if val < 0.0 {
		buf_write_string(&w, "-")
		val = -val
	}

	if val < 999.95 {
		prec := abs(val - math.round(val)) < 0.05 ? 0 : 1
		buf_write_float(&w, val, 'f', prec)
	} else {
		buf_write_scaled_number(&w, val)
	}
	return buf_to_string(&w)
}

// ------------------------------------------------------------------------------------------------
// format_rate formats per second rates into `buf` with 1 decimal below 100 fractional rates stay
// readable, and delegates to format_number once the rounded value reaches 100 or more.
format_rate :: proc(amount: f64, buf: []u8) -> string {
	if !is_finite(amount) || amount <= 0.0 {
		// fractional number
		w := Buf_Writer{buf = buf}
		buf_write_string(&w, "0.0")
		return buf_to_string(&w)
	}

	if math.round(amount * 10.0) / 10.0 >= 100.0 {
		// 100 or bigger, we have a solution for this
		return format_number(amount, buf)
	}

	w := Buf_Writer{buf = buf}
	buf_write_float(&w, amount, 'f', 1)

	return buf_to_string(&w)
}

// ------------------------------------------------------------------------------------------------
// format_duration formats elapsed seconds into a time string like "45 seconds" etc.
format_duration :: proc(seconds: f64, buf: []u8) -> string {
	w := Buf_Writer{buf = buf}
	if !is_finite(seconds) || seconds <= 0.0 {
		// unsure what this number is, assume it's 0 seconds
		buf_write_string(&w, "0 seconds")
		return buf_to_string(&w)
	}

	sec := min(seconds, 1e12)
	if sec < 60.0 {
		// less than a minute
		whole_sec := i64(math.floor(sec))
		buf_write_int(&w, whole_sec)
		buf_write_string(&w, whole_sec == 1 ? " second" : " seconds")
		return buf_to_string(&w)
	}

	mins := i64(math.floor(sec / 60.0))
	if mins < 60 {
		// less than an hour
		buf_write_int(&w, mins)
		buf_write_string(&w, mins == 1 ? " minute" : " minutes")
		return buf_to_string(&w)
	}

	hours := mins / 60
	rem_mins := mins % 60
	buf_write_int(&w, hours)
	buf_write_string(&w, hours == 1 ? " hour" : " hours")
	if rem_mins > 0 {
		buf_write_string(&w, " ")
		buf_write_int(&w, rem_mins)
		buf_write_string(&w, "m")
	}
	return buf_to_string(&w)
}
