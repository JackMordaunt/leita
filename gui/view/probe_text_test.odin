package leita_view

import "core:strconv"
import "core:strings"
import "core:testing"

import "jm:ui"

// probe_said is the probe's semantics report with every \uXXXX escape decoded
// to its rune. Odin's quoting wrote a printable non-ASCII rune as \uXXXX up to
// dev-2026-09 and writes it raw from dev-2026-11, so a test that spells an
// expectation with the rune passes under both. Controls stay escaped (\n is
// still two bytes), so a name that broke a line is still told from one that
// did not.
probe_said :: proc(p: ^ui.Probe, allocator := context.temp_allocator) -> string {
	return decode_escapes(ui.probe_semantics(p, allocator), allocator)
}

decode_escapes :: proc(s: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	for i := 0; i < len(s); {
		if s[i] == '\\' && i + 1 < len(s) {
			if s[i + 1] == 'u' && i + 6 <= len(s) {
				if v, ok := strconv.parse_u64_of_base(s[i + 2:i + 6], 16); ok {
					strings.write_rune(&b, rune(v))
					i += 6
					continue
				}
			}
			// Another escape, \\ included: keep both bytes so \\u is not read as \u.
			strings.write_string(&b, s[i:i + 2])
			i += 2
			continue
		}
		strings.write_byte(&b, s[i])
		i += 1
	}
	return strings.to_string(b)
}

@(test)
decoding_escapes_reads_a_rune_either_way :: proc(t: ^testing.T) {
	testing.expect_value(t, decode_escapes(`a␊b`), "a␊b")
	testing.expect_value(t, decode_escapes("a␊b"), "a␊b")
	testing.expect_value(t, decode_escapes(`a\nb`), `a\nb`)
	testing.expect_value(t, decode_escapes(`a\\u240ab`), `a\\u240ab`)
	testing.expect_value(t, decode_escapes(`‮`), "‮")
}
