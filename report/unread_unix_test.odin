#+build linux, darwin
package report

import "core:fmt"
import "core:log"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:testing"

import "../scan"
import "../survey"
import "../walk"

// The HTML reports one unread folder while this fixture denies access.
// Opening that folder removes the partial-scan notice. Skip this fixture
// when the effective user ID is zero.
@(test)
html_marks_a_scan_with_an_unread_folder_as_partial :: proc(t: ^testing.T) {
	if posix.geteuid() == 0 {
		log.info("skipped: effective user ID is zero")
		return
	}
	dir, dir_err := os.temp_directory(context.temp_allocator)
	testing.expect(t, dir_err == nil, "no temp directory")
	root := fmt.tprintf(
		"%s/leita_report_unread_%d",
		strings.trim_right(dir, "/"),
		os.get_pid(),
	)
	locked := fmt.tprintf("%s/locked", root)
	os.chmod(locked, {.Read_User, .Write_User, .Execute_User})
	os.remove_all(root)
	defer os.remove_all(root)

	testing.expect(t, os.make_directory(root) == nil, "could not make the root")
	testing.expect(t, os.make_directory(locked) == nil, "could not make locked")
	testing.expect(
		t,
		os.write_entire_file(fmt.tprintf("%s/a.txt", root), "visible") == nil,
		"no a",
	)
	testing.expect(
		t,
		os.write_entire_file(fmt.tprintf("%s/secret.bin", locked), "hidden") == nil,
		"no secret",
	)
	testing.expect(t, os.chmod(locked, {}) == nil, "could not lock the directory")
	defer os.chmod(locked, {.Read_User, .Write_User, .Execute_User})

	html, count := html_of_scan(t, root)
	testing.expect_value(t, count, 1)
	testing.expect(
		t,
		strings.contains(
			html,
			"1 folder could not be read. Totals are partial and exclude what that folder holds.",
		),
	)
	testing.expect(t, strings.contains(html, "a.txt"))
	testing.expect(t, !strings.contains(html, "secret.bin"), "an unread folder's file was listed")

	testing.expect(
		t,
		os.chmod(locked, {.Read_User, .Write_User, .Execute_User}) == nil,
		"no unlock",
	)
	opened, none := html_of_scan(t, root)
	testing.expect_value(t, none, 0)
	testing.expect(t, !strings.contains(opened, "could not be read"))
	testing.expect(t, !strings.contains(opened, "Totals are partial"))
	testing.expect(t, strings.contains(opened, "secret.bin"))
}

@(private)
html_of_scan :: proc(t: ^testing.T, root: string) -> (html: string, unread: u64) {
	tree: scan.Tree
	testing.expect_value(t, scan.tree_init(&tree, 1), scan.Error.None)
	defer scan.tree_destroy(&tree)

	testing.expect_value(t, walk.read(root, &tree), walk.Error.None)

	roll: survey.Rollup
	defer survey.rollup_destroy(&roll)

	survey.rollup_advance(&roll, &tree)

	target, _, err := scan.resolve(root)
	testing.expect_value(t, err, scan.Error.None)
	defer scan.target_destroy(&target)

	r := build(&tree, &roll, {target = target, engine = .Walk}, {top = 5})
	defer destroy(&r)
	sb := strings.builder_make(context.temp_allocator)
	write_html(&sb, &r)
	return strings.clone(strings.to_string(sb), context.temp_allocator), r.unread
}
