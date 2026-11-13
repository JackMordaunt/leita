package leita_licence

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
file_import_selects_one_line_and_bounds_the_receipt :: proc(t: ^testing.T) {
	base, base_err := os.temp_directory(context.temp_allocator)
	testing.expect(t, base_err == nil)
	file := fmt.tprintf("%s/leita-import-%d.txt", base, os.get_pid())
	defer os.remove(file)
	line :: "leita.payload.signature"
	for text in ([]string{line, line + "\n", "Leita Pro\r\nOrder reference: order_1\r\nPaid through: 2027-10-19\r\n\r\nReceipt key:\r\nKEY\r\n\r\nSigned licence:\r\nleita.payload.signature\r\n", "leita1.payload.signature"}) {
		testing.expect(t, os.write_entire_file(file, text) == nil)
		got, err := read_import(file)
		testing.expect_value(t, err, Error.None)
		testing.expect_value(t, got, "leita1.payload.signature" if strings.has_prefix(text, "leita1.") else line)
	}
	for text in ([]string{"Leita Pro\nReceipt key:\nKEY\n", "Leita Pro\nleita.a.b\nleita.c.d", "Leita Pro\nleita.broken\nleita.a.b", strings.repeat("x", IMPORT_MAX + 1, context.temp_allocator)}) {
		testing.expect(t, os.write_entire_file(file, text) == nil)
		_, err := read_import(file)
		testing.expect_value(t, err, Error.Malformed)
	}
}
