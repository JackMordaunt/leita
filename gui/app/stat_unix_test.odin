#+build linux, darwin, freebsd, openbsd, netbsd
package leita_app

import "core:strings"
import "core:sys/posix"

// stat_blocks is what st_blocks says the file occupies, the walk's source for
// a regular file off Windows. The trash audit is compared with the scan's disk
// figure, and that figure with this.
@(private)
stat_blocks :: proc(path: string) -> u64 {
	st: posix.stat_t
	posix.lstat(strings.clone_to_cstring(path, context.temp_allocator), &st)
	return u64(st.st_blocks) * 512
}
