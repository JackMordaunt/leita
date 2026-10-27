#+build linux
package leita_files

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:testing"

// fixture is a private directory under the temp dir, named with the process id.
@(private = "file")
fixture :: proc(t: ^testing.T, name: string) -> string {
	base, _ := os.temp_directory(context.temp_allocator)
	root := strings.concatenate(
		{base, fmt.tprintf("/leita_files_%s_%d", name, os.get_pid())},
		context.temp_allocator,
	)
	os.remove_all(root)
	testing.expect(t, os.make_directory_all(root) == nil)
	return root
}

@(private = "file")
join_path :: proc(dir, name: string) -> string {
	return strings.concatenate({dir, name}, context.temp_allocator)
}

@(private = "file")
write_file :: proc(path, text: string) -> bool {
	return os.write_entire_file(path, transmute([]u8)text) == nil
}

/*
A directory swapped for a symlink must not redirect a delete onto the link's
target. via points at decoy, so the path reads as via/tree while the directory
that would be emptied is decoy/tree.
*/
@(test)
a_delete_refuses_a_symlink_ancestor :: proc(t: ^testing.T) {
	root := fixture(t, "symlink_delete")
	defer os.remove_all(root)
	real := join_path(root, "/real/tree")
	decoy := join_path(root, "/decoy/tree")
	testing.expect(t, os.make_directory_all(real) == nil)
	testing.expect(t, os.make_directory_all(decoy) == nil)
	testing.expect(t, write_file(join_path(real, "/secret"), "real"))
	testing.expect(t, write_file(join_path(decoy, "/keep"), "decoy"))
	testing.expect(t, os.symlink(join_path(root, "/decoy"), join_path(root, "/via")) == nil)

	_, _, err := delete_tree(join_path(root, "/via/tree"))
	testing.expect_value(t, err, Error.Not_Directory)
	testing.expect(t, os.exists(join_path(decoy, "/keep")), "the substituted tree is untouched")
	testing.expect(t, os.exists(join_path(real, "/secret")), "the other tree is untouched")

	failed, _, err2 := delete_tree(real)
	testing.expect_value(t, err2, Error.None)
	testing.expect_value(t, failed, 0)
	testing.expect(
		t,
		!os.exists(join_path(real, "/secret")),
		"a real directory chain still deletes",
	)
}

// Same substitution for a rename: the decoy's file must stay under its own name.
@(test)
a_rename_refuses_a_symlink_ancestor :: proc(t: ^testing.T) {
	root := fixture(t, "symlink_rename")
	defer os.remove_all(root)
	testing.expect(t, os.make_directory_all(join_path(root, "/real")) == nil)
	testing.expect(t, os.make_directory_all(join_path(root, "/decoy")) == nil)
	testing.expect(t, write_file(join_path(root, "/real/item"), "real"))
	testing.expect(t, write_file(join_path(root, "/decoy/item"), "decoy"))
	testing.expect(t, os.symlink(join_path(root, "/decoy"), join_path(root, "/via")) == nil)

	_, err := rename(join_path(root, "/via/item"), "item-new", context.temp_allocator)
	testing.expect_value(t, err, Error.Not_Directory)
	testing.expect(t, os.exists(join_path(root, "/decoy/item")), "the decoy was not renamed")
	testing.expect(t, !os.exists(join_path(root, "/decoy/item-new")))
	testing.expect(t, os.exists(join_path(root, "/real/item")))

	to, err2 := rename(join_path(root, "/real/item"), "item-new", context.temp_allocator)
	testing.expect_value(t, err2, Error.None)
	testing.expect_value(t, to, join_path(root, "/real/item-new"))
	testing.expect(t, os.exists(to))
}

/*
A relative source has no directory in the string. The old join treated that as
the root and asked to rename the file to /<name>. child_path is what rename joins
with, and a file in the working directory is renamed there, not into the root.
Running as root is skipped: the old join would try to create /<name>.
*/
@(test)
a_relative_rename_stays_in_the_working_directory :: proc(t: ^testing.T) {
	root := fixture(t, "relative_rename")
	defer os.remove_all(root)
	testing.expect_value(t, child_path("", "item-new", context.temp_allocator), "item-new")
	testing.expect_value(t, child_path(".", "item-new", context.temp_allocator), "item-new")
	testing.expect_value(
		t,
		child_path(root, "item-new", context.temp_allocator),
		join_path(root, "/item-new"),
	)
	testing.expect_value(t, child_path("/", "item-new", context.temp_allocator), "/item-new")

	testing.expect(t, write_file(join_path(root, "/item"), "x"))
	to, err := rename(join_path(root, "/item"), "item-new", context.temp_allocator)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, to, join_path(root, "/item-new"))
	testing.expect(t, !os.exists("/item-new"))

	if posix.geteuid() == 0 {
		return
	}
	wd, werr := os.get_working_directory(context.temp_allocator)
	testing.expect(t, werr == nil)
	name := fmt.tprintf("leita-relative-636-%d", os.get_pid())
	renamed := fmt.tprintf("%s-new", name)
	full :=
		name if strings.has_suffix(wd, "/") else strings.concatenate({wd, "/", name}, context.temp_allocator)
	landed :=
		renamed if strings.has_suffix(wd, "/") else strings.concatenate({wd, "/", renamed}, context.temp_allocator)
	root_dest := strings.concatenate({"/", renamed}, context.temp_allocator)
	testing.expect(t, !os.exists(root_dest))
	defer os.remove(full)
	defer os.remove(landed)
	defer if os.exists(root_dest) {
		os.remove(root_dest)
	}
	testing.expect(t, write_file(full, "x"))
	rel, rerr := rename(name, renamed, context.temp_allocator)
	testing.expect_value(t, rerr, Error.None)
	testing.expect_value(t, rel, renamed)
	testing.expect(t, os.exists(landed), "the relative rename stayed in the working directory")
	testing.expect(t, !os.exists(root_dest), "nothing was renamed into the root")
}

// An unsearchable directory is still emptied, and the chmod that opens it does
// not follow a symlink standing in for that directory.
@(test)
a_chmod_of_an_unsearchable_directory_does_not_follow_a_link :: proc(t: ^testing.T) {
	root := fixture(t, "chmod_nofollow")
	defer os.remove_all(root)
	locked := join_path(root, "/tree/locked")
	testing.expect(t, os.make_directory_all(locked) == nil)
	testing.expect(t, write_file(join_path(locked, "/f"), "x"))
	testing.expect(t, os.change_mode(locked, {}) == nil)

	failed, _, err := delete_tree(join_path(root, "/tree"))
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, failed, 0)
	testing.expect(t, !os.exists(locked), "the unsearchable directory was deleted")

	victim := join_path(root, "/victim")
	testing.expect(t, os.make_directory(victim) == nil)
	testing.expect(t, write_file(join_path(victim, "/secret"), "s"))
	kept := os.Permissions{.Read_User, .Write_User, .Execute_User}
	testing.expect(t, os.change_mode(victim, kept) == nil)
	holder := join_path(root, "/holder")
	testing.expect(t, os.make_directory(holder) == nil)
	testing.expect(t, os.symlink(victim, join_path(holder, "/link")) == nil)
	dir, _ := open_dir_at(posix.AT_FDCWD, strings.clone_to_cstring(holder, context.temp_allocator), true)
	testing.expect(t, dir != -1)
	defer posix.close(dir)
	followed := fchmod_nofollow(
		dir,
		strings.clone_to_cstring("link", context.temp_allocator),
		posix.S_IRWXU + posix.S_IRWXG + posix.S_IRWXO,
	)
	testing.expect(t, !followed, "a symlink is not chmod'd")
	info, serr := os.stat(victim, context.temp_allocator)
	testing.expect(t, serr == nil)
	testing.expect_value(t, info.mode & os.Permissions_All, kept)
}

/*
Trash resolves both the source and its own files directory without following a
symlink. XDG_DATA_HOME points the test at the fixture, never the home Trash.
*/
@(test)
a_trash_refuses_a_symlink_ancestor_and_a_linked_files_directory :: proc(t: ^testing.T) {
	root := fixture(t, "symlink_trash")
	defer os.remove_all(root)
	data := join_path(root, "/data")
	testing.expect(t, os.make_directory_all(join_path(root, "/real")) == nil)
	testing.expect(t, os.make_directory_all(join_path(root, "/decoy")) == nil)
	testing.expect(t, os.make_directory_all(join_path(root, "/public")) == nil)
	testing.expect(t, write_file(join_path(root, "/real/note"), "real"))
	testing.expect(t, write_file(join_path(root, "/decoy/note"), "decoy"))
	testing.expect(t, os.symlink(join_path(root, "/decoy"), join_path(root, "/via")) == nil)

	prev := os.get_env("XDG_DATA_HOME", context.temp_allocator)
	testing.expect(t, os.set_env("XDG_DATA_HOME", data) == nil)
	defer {
		if prev == "" {
			os.unset_env("XDG_DATA_HOME")
		} else {
			os.set_env("XDG_DATA_HOME", prev)
		}
	}

	err := trash(join_path(root, "/via/note"))
	testing.expect_value(t, err, Error.Not_Directory)
	testing.expect(t, os.exists(join_path(root, "/decoy/note")), "the decoy was not trashed")
	testing.expect(t, !os.exists(join_path(data, "/Trash/files/note")))

	err = trash(join_path(root, "/real/note"))
	testing.expect_value(t, err, Error.None)
	testing.expect(t, !os.exists(join_path(root, "/real/note")))
	testing.expect(
		t,
		os.exists(join_path(data, "/Trash/files/note")),
		"a real path still reaches the Trash",
	)
	testing.expect(t, os.exists(join_path(data, "/Trash/info/note.trashinfo")))

	// The files directory itself is now a link to somewhere else on this disk.
	testing.expect(t, os.remove_all(join_path(data, "/Trash/files")) == nil)
	testing.expect(
		t,
		os.symlink(join_path(root, "/public"), join_path(data, "/Trash/files")) == nil,
	)
	testing.expect(t, write_file(join_path(root, "/real/second"), "second"))
	err = trash(join_path(root, "/real/second"))
	testing.expect_value(t, err, Error.Not_Directory)
	testing.expect(t, os.exists(join_path(root, "/real/second")), "the file stayed put")
	entries, _ := os.read_all_directory_by_path(join_path(root, "/public"), context.temp_allocator)
	testing.expect_value(t, len(entries), 0)
}

// open_directory opens a folder and refuses a link at any step of the path, whatever
// the architecture numbers the open flags as: on arm64 the posix package's flags
// opened no folder and followed every link.
@(test)
a_folder_opens_and_a_link_in_its_path_is_refused :: proc(t: ^testing.T) {
	root := fixture(t, "open_directory")
	defer os.remove_all(root)
	testing.expect(t, os.make_directory(fmt.tprintf("%s/real", root)) == nil, "could not make the folder")
	testing.expect(t, os.symlink(fmt.tprintf("%s/real", root), fmt.tprintf("%s/via", root)) == nil, "could not link")

	fd, err := open_directory(fmt.tprintf("%s/real", root))
	testing.expect_value(t, err, Error.None)
	if err == .None {
		posix.close(fd)
	}
	fd, err = open_directory(fmt.tprintf("%s/via", root))
	testing.expect_value(t, err, Error.Not_Directory)
	if err == .None {
		posix.close(fd)
	}
	_, err = open_directory(fmt.tprintf("%s/absent", root))
	testing.expect_value(t, err, Error.Missing)
}

// Same device, a different mount id, and not a mount root. The device arm and
// the mount table must not be what catches this.
@(test)
another_mount_id_on_the_same_device_is_left :: proc(t: ^testing.T) {
	b := Bounds {
		device = 4,
		mount  = 2,
	}
	e := Look {
		device     = 4,
		mount      = 9,
		mount_root = false,
	}
	testing.expect(t, crosses(&b, e), "another mount id was entered")
}

// Mount id 0 leaves the mount-id arm idle. The mount table is the only signal.
@(test)
a_mount_table_point_on_the_same_device_is_left :: proc(t: ^testing.T) {
	points := make(map[[2]u64]struct {})
	defer delete(points)

	points[[2]u64{4, 9}] = {}
	b := Bounds {
		device = 4,
		mount  = 0,
		points = points,
	}
	e := Look {
		device     = 4,
		inode      = 9,
		mount      = 0,
		mount_root = false,
	}
	testing.expect(t, crosses(&b, e), "a mount-table point was entered")
}

@(test)
open_directory_refuses_a_dotdot_component :: proc(t: ^testing.T) {
	root := fixture(t, "dotdot_open")
	defer os.remove_all(root)

	secret := join_path(root, "/secret")
	testing.expect(t, os.make_directory_all(join_path(root, "/inner")) == nil)
	testing.expect(t, os.make_directory_all(secret) == nil)
	testing.expect(t, write_file(join_path(secret, "/keep"), "stay"))

	fd, err := open_directory(join_path(root, "/inner/../secret"))
	testing.expect_value(t, err, Error.Not_Directory)
	if fd != -1 {
		posix.close(fd)
	}
	kept, _ := os.read_entire_file(join_path(secret, "/keep"), context.temp_allocator)
	testing.expect_value(t, string(kept), "stay")
}

@(test)
a_symlink_is_a_link_and_a_directory_is_not :: proc(t: ^testing.T) {
	root := fixture(t, "is_link")
	defer os.remove_all(root)

	dir := join_path(root, "/dir")
	testing.expect(t, os.make_directory(dir) == nil)
	testing.expect(t, os.symlink(dir, join_path(root, "/link")) == nil)
	testing.expect(t, is_link(join_path(root, "/link")), "a symlink is not a link")
	testing.expect(t, !is_link(dir), "a directory is a link")
}

@(test)
rename_noreplace_leaves_a_file_already_there :: proc(t: ^testing.T) {
	root := fixture(t, "rename_noreplace")
	defer os.remove_all(root)

	from := join_path(root, "/from")
	to := join_path(root, "/to")
	testing.expect(t, write_file(from, "from"))
	testing.expect(t, write_file(to, "to"))

	testing.expect_value(t, rename_noreplace(from, to), Error.Exists)
	kept, _ := os.read_entire_file(to, context.temp_allocator)
	testing.expect_value(t, string(kept), "to")
	testing.expect(t, os.exists(from), "the source was removed")
}

@(test)
create_new_at_leaves_a_file_already_there :: proc(t: ^testing.T) {
	root := fixture(t, "create_new_at")
	defer os.remove_all(root)

	testing.expect(t, write_file(join_path(root, "/keep"), "old"))
	parent, err := open_directory(root)
	testing.expect_value(t, err, Error.None)
	if err != .None {
		return
	}
	defer posix.close(parent)

	fd, errno := create_new_at(parent, "keep")
	if fd != -1 {
		posix.close(fd)
	}
	testing.expect_value(t, fd, posix.FD(-1))
	testing.expect_value(t, errno, posix.Errno.EEXIST)
	kept, _ := os.read_entire_file(join_path(root, "/keep"), context.temp_allocator)
	testing.expect_value(t, string(kept), "old")
}

// The directory is looked at, then replaced with another directory before it is
// opened. The bytes in the replacement must stay.
@(private = "file", thread_local)
entered_swap: struct {
	name:    string,
	dir:     string,
	target:  string,
	done:    bool,
	swapped: bool,
}

@(private = "file")
swap_directory_on_enter :: proc(name: string) {
	if entered_swap.done || name != entered_swap.name {
		return
	}
	entered_swap.done = true
	if os.rename(entered_swap.dir, fmt.tprintf("%s.real", entered_swap.dir)) != nil {
		return
	}
	entered_swap.swapped = os.rename(entered_swap.target, entered_swap.dir) == nil
}

@(test)
a_directory_replaced_during_a_delete_is_left :: proc(t: ^testing.T) {
	root := fixture(t, "delete_swap")
	defer os.remove_all(root)
	defer before_enter = nil

	sub := join_path(root, "/tree/swapped")
	decoy := join_path(root, "/decoy")
	testing.expect(t, os.make_directory_all(sub) == nil)
	testing.expect(t, os.make_directory_all(decoy) == nil)
	testing.expect(t, write_file(join_path(sub, "/inside"), "inside"))
	testing.expect(t, write_file(join_path(decoy, "/keep"), "decoy"))

	entered_swap = {
		name   = "swapped",
		dir    = sub,
		target = decoy,
	}
	before_enter = swap_directory_on_enter
	failed, _, err := delete_tree(join_path(root, "/tree"))
	testing.expect(t, entered_swap.swapped, "the directory was not replaced")
	testing.expect(t, os.exists(join_path(root, "/tree/swapped/keep")), "the replacement was deleted")
	testing.expect_value(t, err, Error.Partly)
	testing.expect_value(t, failed, 1)
}

@(test)
trash_refuses_a_dotdot_name :: proc(t: ^testing.T) {
	root := fixture(t, "trash_dotdot")
	defer os.remove_all(root)

	work := join_path(root, "/work")
	testing.expect(t, os.make_directory(work) == nil)
	testing.expect(t, write_file(join_path(work, "/keep"), "stay"))

	err := trash_into(join_path(work, "/.."), join_path(root, "/bin"))
	testing.expect_value(t, err, Error.Not_Directory)
	kept, _ := os.read_entire_file(join_path(work, "/keep"), context.temp_allocator)
	testing.expect_value(t, string(kept), "stay")
	testing.expect(t, os.exists(work), "the parent was moved")
}
