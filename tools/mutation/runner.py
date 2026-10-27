#!/usr/bin/env python3
"""Mutation runner for reclaim, file delete/rename/trash, walk boundaries, and the licence gate.

Copies this tree to a disposable directory, applies one manifest entry, builds and
runs the named tests, then writes the original bytes back and checks them. The
checkout passed as --root is only read. Compilation failures, timeouts, and
infrastructure errors are not kills. A pass counts only when the test binary
ran and reported a positive Finished count. Windows-only entries are checked
for a unique snippet and reported as not executed on Linux.

    python3 tools/mutation/runner.py --root . --evidence /path/to/evidence
"""

import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

HOST = platform.system().lower()
FINISHED = re.compile(r"Finished\s+(\d+)\s+tests?\b")
HERE = os.path.dirname(os.path.abspath(__file__))


def mutant(id, file, old, new, suites, why, host="linux"):
    return {
        "id": id,
        "file": file,
        "old": old,
        "new": new,
        "suites": suites,
        "why": why,
        "host": host,
    }


# Safety tests that do not need a mount namespace. Names are package.proc.
FILES_TESTS = [
    "leita_files.delete_tree_is_careful_with_links_and_read_only_trees",
    "leita_files.a_partial_delete_says_so_and_counts_only_what_went",
    "leita_files.the_temp_root_a_delete_uses_has_no_link_ancestor",
    "leita_files.a_delete_past_path_max_is_refused_and_removes_nothing",
    "leita_files.a_delete_refuses_a_symlink_ancestor",
    "leita_files.a_rename_refuses_a_symlink_ancestor",
    "leita_files.a_relative_rename_stays_in_the_working_directory",
    "leita_files.a_chmod_of_an_unsearchable_directory_does_not_follow_a_link",
    "leita_files.a_trash_refuses_a_symlink_ancestor_and_a_linked_files_directory",
    "leita_files.a_folder_opens_and_a_link_in_its_path_is_refused",
    "leita_files.a_trash_past_path_max_moves_only_that_folder",
    "leita_files.a_delete_the_disk_refuses_part_way_says_what_went",
    "leita_files.a_trash_the_disk_refuses_leaves_the_entry_and_no_info",
    "leita_files.a_new_file_never_replaces_one",
    "leita_files.a_path_still_there_is_never_a_success",
    "leita_files.a_failure_with_the_path_gone_is_not_called_a_refusal",
    "leita_files.a_refusal_says_nothing_was_deleted",
    "leita_files.another_mount_id_on_the_same_device_is_left",
    "leita_files.a_mount_table_point_on_the_same_device_is_left",
    "leita_files.open_directory_refuses_a_dotdot_component",
    "leita_files.a_symlink_is_a_link_and_a_directory_is_not",
    "leita_files.rename_noreplace_leaves_a_file_already_there",
    "leita_files.create_new_at_leaves_a_file_already_there",
    "leita_files.a_directory_replaced_during_a_delete_is_left",
    "leita_files.trash_refuses_a_dotdot_name",
]
WALK_TESTS = [
    "walk.test_walk_does_not_follow_a_symlink_by_default",
    "walk.test_walk_follows_a_symlink_when_asked",
    "walk.test_a_loop_of_links_ends_when_followed",
    "walk.test_a_directory_on_another_device_is_a_mount",
    "walk.test_replacing_a_directory_with_a_symlink_is_not_followed",
    "walk.test_replacing_an_intermediate_directory_is_not_followed",
    "walk.test_a_component_walk_does_not_follow_a_symlink",
    "walk.test_a_symlink_to_the_root_is_read",
    "walk.test_rel_under_rejects_a_sibling_prefix",
    "walk.test_an_automount_attribute_is_a_mount",
    "walk.test_a_walk_without_an_anchor_does_not_open_the_path",
    "walk.test_the_walk_stays_on_one_filesystem_but_not_one_device",
]
WALK_MOUNT_TESTS = [
    "walk.test_a_bind_of_an_ancestor_is_a_mount",
    "walk.test_a_bind_of_a_walked_tree_is_counted_once",
    "walk.test_a_tmpfs_inside_a_tmpfs_is_a_mount",
    "walk.test_a_symlink_loop_is_followed_once",
]

SUITES = {
    "reclaim": {"pkg": "reclaim", "tests": None, "mount": False},
    "licence": {"pkg": "licence", "tests": None, "mount": False},
    "files": {"pkg": "gui/files", "tests": FILES_TESTS, "mount": False},
    "files_mount": {
        "pkg": "gui/files",
        "tests": ["leita_files.a_delete_never_crosses_a_mount"],
        "mount": True,
    },
    "walk": {"pkg": "walk", "tests": WALK_TESTS, "mount": False},
    "walk_mount": {"pkg": "walk", "tests": WALK_MOUNT_TESTS, "mount": True},
}

MUTANTS = [
    mutant(
        "reclaim-root-never-refused",
        "reclaim/reclaim_resolve_unix.odin",
        "\treturn !root_may_delete(path, u32(st.st_uid), who, euid)\n",
        "\treturn false\n",
        ["reclaim"],
        "root is never refused, so a symlink out of the home can be deleted",
    ),
    mutant(
        "reclaim-unreadable-not-refused",
        "reclaim/reclaim_resolve_unix.odin",
        "\tif posix.lstat(cpath, &st) != .OK {\n\t\treturn true\n",
        "\tif posix.lstat(cpath, &st) != .OK {\n\t\treturn false\n",
        ["reclaim"],
        "a path root cannot stat is offered instead of refused",
    ),
    mutant(
        "reclaim-root-ignores-owner",
        "reclaim/reclaim.odin",
        "\tif !ok || uid != u64(owner) {\n\t\treturn false\n\t}\n",
        "\tif !ok || (uid != u64(owner) && false) {\n\t\treturn false\n\t}\n",
        ["reclaim"],
        "root may delete another user's directory under the invoker's home",
    ),
    mutant(
        "reclaim-root-any-resolved-path",
        "reclaim/reclaim.odin",
        "\trel, inside := within(judged.path, base.path, platform)\n\treturn inside && rel != \"\"\n",
        "\treturn true\n",
        ["reclaim"],
        "after confinement, root may delete a path that is not under the home",
    ),
    mutant(
        "reclaim-dotdot-through-file",
        "reclaim/reclaim_resolve_unix.odin",
        "\t\tcase \"..\":\n\t\t\t// \"..\" of a file is not the parent. Refuse rather than cancel it.\n\t\t\tif !is_directory(cur) {\n\t\t\t\treturn {\"\", false}\n\t\t\t}\n",
        "\t\tcase \"..\":\n",
        ["reclaim"],
        "\"..\" after a file is cancelled instead of refused",
    ),
    mutant(
        "reclaim-file-component-entered",
        "reclaim/reclaim_resolve_unix.odin",
        "\t\t// The next name is inside cur, so cur has to be a directory. A file\n\t\t// here is the same refusal as \"..\" after it: the rest was not walked.\n\t\tif !is_directory(cur) {\n\t\t\treturn {\"\", false}\n\t\t}\n",
        "",
        ["reclaim"],
        "a component after a file is resolved instead of refused",
    ),
    mutant(
        "reclaim-directory-check-always-true",
        "reclaim/reclaim_resolve_unix.odin",
        "\treturn posix.S_ISDIR(st.st_mode)\n",
        "\treturn true\n",
        ["reclaim"],
        "any stat-able path counts as a directory, so confinement walks through files",
    ),
    mutant(
        "reclaim-realpath-error-is-missing",
        "reclaim/reclaim_resolve_unix.odin",
        "\t\tif posix.errno() == .ENOENT {\n",
        "\t\tif posix.errno() != .ENOENT {\n",
        ["reclaim"],
        "a realpath failure other than a missing tail is treated as a missing tail",
    ),
    mutant(
        "reclaim-lexical-dotdot-escapes",
        "reclaim/reclaim_resolve_unix.odin",
        "\t\tcase \"..\":\n\t\t\tif extra == 0 {\n\t\t\t\treturn \"\", false\n\t\t\t}\n\t\t\tcur = dir_parent(cur)\n",
        "\t\tcase \"..\":\n\t\t\tcur = dir_parent(cur)\n",
        ["reclaim"],
        "a lexical \"..\" climbs out of the last resolved directory",
    ),
    mutant(
        "reclaim-system-dirs-offered",
        "reclaim/reclaim.odin",
        "\tfor dir in f.system {\n\t\tif _, ok := within(path, dir, f.platform); ok {\n\t\t\treturn true\n\t\t}\n\t}\n",
        "\tfor dir in f.system {\n\t\tif _, ok := within(path, dir, f.platform); ok {\n\t\t\treturn false\n\t\t}\n\t}\n",
        ["reclaim"],
        "a system directory is not treated as one, so it can be offered",
    ),
    mutant(
        "reclaim-programs-offered",
        "reclaim/reclaim.odin",
        "\tfor dir in f.programs {\n\t\tif _, ok := within(path, dir, f.platform); ok {\n\t\t\treturn true\n\t\t}\n\t}\n",
        "\tfor dir in f.programs {\n\t\tif _, ok := within(path, dir, f.platform); ok {\n\t\t\treturn false\n\t\t}\n\t}\n",
        ["reclaim"],
        "a user's installed programs are offered as reclaim candidates",
    ),
    mutant(
        "reclaim-everything-leads-to-own",
        "reclaim/reclaim.odin",
        "leads_to_own :: proc(f: ^Finder, path: string) -> bool {\n\tfor dir in f.own {\n\t\tif _, ok := within(dir, path, f.platform); ok {\n\t\t\treturn true\n\t\t}\n\t}\n\treturn false\n",
        "leads_to_own :: proc(f: ^Finder, path: string) -> bool {\n\treturn true\n",
        ["reclaim"],
        "every directory is treated as leading to the user's own, so system trees are searched",
    ),
    mutant(
        "reclaim-toplevel-home-is-own",
        "reclaim/reclaim.odin",
        "\tif len(home) > 1 && strings.index_any(home[1:], separators(platform)) >= 0 {\n",
        "\tif len(home) > 0 {\n",
        ["reclaim"],
        "a top-level home such as /root is the user's own and is searched",
    ),
    mutant(
        "reclaim-sibling-prefix-is-inside",
        "reclaim/reclaim.odin",
        "\tif strings.index_byte(separators(platform), path[n]) < 0 {\n\t\treturn \"\", false\n\t}\n\treturn path[n + 1:], true\n",
        "\treturn path[n + 1:], true\n",
        ["reclaim"],
        "a path that only shares a prefix with a directory counts as inside it",
    ),
    mutant(
        "reclaim-windows-case-must-differ",
        "reclaim/reclaim.odin",
        "\t\tif fold(a[i]) != fold(b[i]) {\n\t\t\treturn false\n",
        "\t\tif fold(a[i]) == fold(b[i]) {\n\t\t\treturn false\n",
        ["reclaim"],
        "Windows path comparison rejects names whose folded letters match",
    ),
    mutant(
        "reclaim-zero-byte-bin-injected",
        "reclaim/reclaim.odin",
        "\t\tif b.bytes == 0 {\n\t\t\tcontinue\n",
        "\t\tif b.bytes != 0 {\n\t\t\tcontinue\n",
        ["reclaim"],
        "a shell size of zero is injected and a non-zero bin is skipped",
    ),
    mutant(
        "reclaim-empty-sid-is-a-bin",
        "reclaim/reclaim.odin",
        "\tif sid == \"\" || path == \"\" {\n\t\treturn false\n\t}\n",
        "",
        ["reclaim"],
        "an empty SID or path still matches a Recycle Bin",
    ),
    mutant(
        "reclaim-any-volume-child-is-trash",
        "reclaim/reclaim.odin",
        "\treturn strings.has_prefix(rest, TRASHES) && rest[len(TRASHES):] == uid\n",
        "\treturn true\n",
        ["reclaim"],
        "any directory under a volume counts as that user's Trash",
    ),
    mutant(
        "licence-pro-always",
        "licence/pro.odin",
        "\treturn pro_for_this_build(l) || days_left(first, now) > 0\n",
        "\treturn true\n",
        ["licence"],
        "Pro is granted with no line and no evaluation days left",
    ),
    mutant(
        "licence-pro-on-zero-days",
        "licence/pro.odin",
        "\treturn pro_for_this_build(l) || days_left(first, now) > 0\n",
        "\treturn pro_for_this_build(l) || days_left(first, now) >= 0\n",
        ["licence"],
        "Pro remains on the day the evaluation reaches zero",
    ),
    mutant(
        "licence-equal-instant-excluded",
        "licence/licence.odin",
        "\t\treturn release_at <= l.paid_through\n",
        "\t\treturn release_at < l.paid_through\n",
        ["licence"],
        "a release stamped exactly at paid-through is not Pro",
    ),
    mutant(
        "licence-paid-through-ignored",
        "licence/licence.odin",
        "\t\treturn release_at <= l.paid_through\n",
        "\t\treturn true\n",
        ["licence"],
        "an annual line grants Pro after paid-through and with no stamp",
    ),
    mutant(
        "licence-feature-set-ignored",
        "licence/licence.odin",
        "\t\tif l.features != FEATURES_PRO || !instant_ok(l.paid_through) || !instant_ok(release_at) {\n",
        "\t\tif !instant_ok(l.paid_through) || !instant_ok(release_at) {\n",
        ["licence"],
        "a line whose feature set is not pro still grants Pro",
    ),
    mutant(
        "licence-signature-not-required",
        "licence/licence.odin",
        "\tif !held {\n\t\treturn {}, .Signature\n\t}\n",
        "",
        ["licence"],
        "a line whose signature did not verify is still read as terms",
    ),
    mutant(
        "licence-empty-key-set-continues",
        "licence/licence.odin",
        "\tif len(keys) == 0 {\n\t\treturn {}, .No_Key\n\t}\n",
        "",
        ["licence"],
        "an empty key set is not refused before the line is read",
    ),
    mutant(
        "licence-trial-over-still-runs",
        "licence/licence.odin",
        "\tif first == TRIAL_OVER {\n\t\treturn 0\n\t}\n",
        "",
        ["licence"],
        "the epoch start, which means the trial is over, is counted as a start",
    ),
    mutant(
        "licence-trial-one-day-past",
        "licence/licence.odin",
        "\tif gone < -CLOCK_SLACK || gone >= TRIAL_DAYS * DAY {\n",
        "\tif gone < -CLOCK_SLACK || gone > TRIAL_DAYS * DAY {\n",
        ["licence"],
        "the evaluation still has a day left at the instant it ends",
    ),
    mutant(
        "licence-future-stamp-kept",
        "licence/licence.odin",
        "\tif time.diff(start, now) < -CLOCK_SLACK {\n\t\treturn TRIAL_OVER\n\t}\n",
        "",
        ["licence"],
        "a start further ahead than the slack still opens the trial",
    ),
    mutant(
        "licence-unwritable-start-is-now",
        "licence/licence.odin",
        "\tif !found && !wrote {\n\t\treturn TRIAL_OVER\n\t}\n",
        "",
        ["licence"],
        "a machine that cannot store the start is told the trial began now",
    ),
    mutant(
        "licence-garbled-seen-clock-allows",
        "licence/licence.odin",
        "\tcase .Garbled:\n\t\treturn false\n",
        "\tcase .Garbled:\n\t\treturn true\n",
        ["licence"],
        "a garbled trial-seen file does not end the trial",
    ),
    mutant(
        "licence-clock-rollback-allows",
        "licence/licence.odin",
        "\t\tif at < seen.secs - slack {\n\t\t\treturn false\n",
        "\t\tif at > seen.secs + slack {\n\t\t\treturn false\n",
        ["licence"],
        "a clock turned back past the slack still keeps the trial",
    ),
    mutant(
        "files-other-device-not-a-cross",
        "gui/files/delete_unix.odin",
        "\tcase e.device != b.device, e.mount_root:\n\t\treturn true\n",
        "\tcase e.device != b.device, e.mount_root:\n\t\treturn false\n",
        ["files_mount"],
        "another device or a mount root is deleted rather than left",
    ),
    mutant(
        "files-other-mount-not-a-cross",
        "gui/files/delete_unix.odin",
        "\tcase b.mount != 0 && e.mount != b.mount:\n\t\treturn true\n",
        "\tcase b.mount != 0 && e.mount != b.mount:\n\t\treturn false\n",
        ["files", "files_mount"],
        "another mount id on the same device is deleted rather than left",
    ),
    mutant(
        "files-mount-table-ignored",
        "gui/files/delete_unix.odin",
        "\treturn [2]u64{e.device, e.inode} in b.points\n",
        "\treturn false\n",
        ["files", "files_mount"],
        "a bind named by the mount table is not treated as a mount point",
    ),
    mutant(
        "files-tree-enters-its-mount",
        "gui/files/delete_unix.odin",
        "\tif crosses(&bounds, at) {\n\t\treturn 0, 0, .Mount_Point\n\t}\n",
        "",
        ["files_mount"],
        "a tree that is itself a mount point is entered",
    ),
    mutant(
        "files-crossed-child-deleted",
        "gui/files/delete_unix.odin",
        "\t\tcase crosses(b, e):\n\t\t\tfailed += 1\n",
        "\t\tcase false:\n\t\t\tfailed += 1\n",
        ["files_mount"],
        "a child on another mount is deleted with the rest of the tree",
    ),
    mutant(
        "files-swapped-directory-followed",
        "gui/files/delete_unix.odin",
        "\tif self_err != .NONE || self.device != at.device || self.inode != at.inode {\n",
        "\tif self_err != .NONE || (self.device != at.device && false) {\n",
        ["files"],
        "a directory swapped for another between look and open is still deleted",
    ),
    mutant(
        "files-dotdot-component-opened",
        "gui/files/delete_unix.odin",
        "\t\tif part == \"..\" {\n\t\t\tposix.close(fd)\n\t\t\treturn -1, .Not_Directory\n\t\t}\n",
        "",
        ["files"],
        "open_directory walks a .. component",
    ),
    mutant(
        "files-link-is-not-a-link",
        "gui/files/delete_unix.odin",
        "\treturn posix.lstat(cpath, &st) == .OK && posix.S_ISLNK(st.st_mode)\n",
        "\treturn posix.lstat(cpath, &st) == .OK && false\n",
        ["files"],
        "a symbolic link is not reported as one, so delete_tree may follow it",
    ),
    mutant(
        "files-delete-follows-link",
        "gui/files/files.odin",
        "\tcase info.type != .Directory, is_link(path):\n",
        "\tcase info.type != .Directory:\n",
        ["files"],
        "delete_tree accepts a symbolic link to a directory",
    ),
    mutant(
        "files-rename-may-replace",
        "gui/files/platform_linux.odin",
        "\t\tuintptr(RENAME_NOREPLACE),\n",
        "\t\tuintptr(0),\n",
        ["files"],
        "renameat2 is allowed to replace the destination",
    ),
    mutant(
        "files-open-dir-follows-links",
        "gui/files/platform_linux.odin",
        "\tflags: linux.Open_Flags = {.DIRECTORY, .CLOEXEC} if follow else {.DIRECTORY, .NOFOLLOW, .CLOEXEC}\n",
        "\tflags: linux.Open_Flags = {.DIRECTORY, .CLOEXEC} if follow else {.DIRECTORY, .CLOEXEC}\n",
        ["files"],
        "open_dir_at follows a symbolic link when follow is false",
    ),
    mutant(
        "files-create-follows-links",
        "gui/files/platform_linux.odin",
        "\tgot, errno := linux.openat(linux.Fd(parent), name, {.WRONLY, .CREAT, .EXCL, .NOFOLLOW, .CLOEXEC}, {.IRUSR, .IWUSR})\n",
        "\tgot, errno := linux.openat(linux.Fd(parent), name, {.WRONLY, .CREAT, .EXCL, .CLOEXEC}, {.IRUSR, .IWUSR})\n",
        ["files"],
        "create_new_at follows a symbolic link at the new name",
    ),
    mutant(
        "files-create-may-replace",
        "gui/files/platform_linux.odin",
        "\tgot, errno := linux.openat(linux.Fd(parent), name, {.WRONLY, .CREAT, .EXCL, .NOFOLLOW, .CLOEXEC}, {.IRUSR, .IWUSR})\n",
        "\tgot, errno := linux.openat(linux.Fd(parent), name, {.WRONLY, .CREAT, .NOFOLLOW, .CLOEXEC}, {.IRUSR, .IWUSR})\n",
        ["files"],
        "create_new_at may open a name that already exists",
    ),
    mutant(
        "files-fchmod-follows-links",
        "gui/files/platform_linux.odin",
        "\tflags := linux.FD_Flags{.SYMLINK_NOFOLLOW}\n",
        "\tflags := linux.FD_Flags{}\n",
        ["files"],
        "fchmodat2 follows a symbolic link when recovering search permission",
    ),
    mutant(
        "files-trash-allows-dotdot",
        "gui/files/platform_linux.odin",
        "\tif base == \"\" || base == \".\" || base == \"..\" || strings.contains_rune(base, '/') {\n",
        "\tif base == \"\" || base == \".\" || strings.contains_rune(base, '/') {\n",
        ["files"],
        "trash accepts a .. name",
    ),
    mutant(
        "walk-descends-into-mounts",
        "walk/walk.odin",
        "\t\tdescend = !e.mount\n",
        "\t\tdescend = true\n",
        ["walk", "walk_mount"],
        "a directory marked a mount is walked",
    ),
    mutant(
        "walk-always-follows-links",
        "walk/walk.odin",
        "\t\tdescend = w.follow\n",
        "\t\tdescend = true\n",
        ["walk"],
        "a symlink is descended into even when the caller did not ask",
    ),
    mutant(
        "walk-enter-ignores-ancestor",
        "walk/mounts_linux.odin",
        "\tif on_path(path, id) || mounted && walked_elsewhere(w, st) {\n",
        "\tif mounted && walked_elsewhere(w, st) {\n",
        ["walk_mount"],
        "a bind of a directory already on the path is entered",
    ),
    mutant(
        "walk-follow-link-loops",
        "walk/mounts_linux.odin",
        "\tif on_path(above, id) {\n\t\treturn false, nil, true\n\t}\n",
        "\tif on_path(above, id) {\n\t\treturn true, above, true\n\t}\n",
        ["walk", "walk_mount"],
        "a symlink to a directory already on the path is followed",
    ),
    mutant(
        "walk-automount-is-walked",
        "walk/read_linux.odin",
        "\tif .AUTOMOUNT in st.attributes {\n\t\treturn true, 0, false\n\t}\n",
        "\tif .AUTOMOUNT in st.attributes {\n\t\treturn false, parent, parent_btrfs\n\t}\n",
        ["walk", "walk_mount"],
        "an automount point is not recorded as a mount",
    ),
    mutant(
        "walk-other-filesystem-is-walked",
        "walk/read_linux.odin",
        "\t\treturn filesystem != parent || fs.fsid == {}, filesystem, false\n",
        "\t\treturn false, filesystem, false\n",
        ["walk", "walk_mount"],
        "a non-btrfs directory on another filesystem is walked",
    ),
    mutant(
        "walk-nofollow-allows-dotdot",
        "walk/read_linux.odin",
        "\t\t\tif comp == \"..\" {\n\t\t\t\tif owned {\n\t\t\t\t\tlinux.close(fd)\n\t\t\t\t}\n\t\t\t\treturn {}, .EXDEV\n\t\t\t}\n",
        "",
        ["walk"],
        "open_nofollow accepts a .. component",
    ),
    mutant(
        "walk-nofollow-follows-links",
        "walk/read_linux.odin",
        "\t\t\tnext, errno := linux.openat(fd, cstring(&buf[0]), {.DIRECTORY, .NOFOLLOW, .CLOEXEC})\n",
        "\t\t\tnext, errno := linux.openat(fd, cstring(&buf[0]), {.DIRECTORY, .CLOEXEC})\n",
        ["walk"],
        "the component walk follows a symbolic link",
    ),
    mutant(
        "walk-open-beneath-follows-links",
        "walk/read_linux.odin",
        "\t\tresolve = RESOLVE_NO_SYMLINKS | RESOLVE_BENEATH,\n",
        "\t\tresolve = RESOLVE_BENEATH,\n",
        ["walk"],
        "openat2 no longer asks the kernel to refuse symlinks",
    ),
    mutant(
        "walk-open-beneath-leaves-root",
        "walk/read_linux.odin",
        "\t\tresolve = RESOLVE_NO_SYMLINKS | RESOLVE_BENEATH,\n",
        "\t\tresolve = RESOLVE_NO_SYMLINKS,\n",
        ["walk"],
        "openat2 no longer asks the kernel to stay beneath the directory",
    ),
    mutant(
        "walk-unanchored-follow-is-default",
        "walk/read_linux.odin",
        "\tif !w.follow {\n\t\tif w.held.errno != .NONE {\n\t\t\treturn {}, w.held.errno\n\t\t}\n\t\treturn {}, .ENOENT\n\t}\n",
        "",
        ["walk"],
        "a walk with no anchor opens the path even when links are not followed",
    ),
    mutant(
        "walk-rel-under-sibling-prefix",
        "walk/path_unix.odin",
        "\tif len(path) <= len(base) || path[:len(base)] != base || path[len(base)] != '/' {\n",
        "\tif len(path) <= len(base) || path[:len(base)] != base {\n",
        ["walk"],
        "a sibling whose name extends the root's name is treated as inside it",
    ),
    mutant(
        "windows-surrogate-never",
        "gui/files/delete_windows.odin",
        "\treturn tag & kstat.IO_REPARSE_TAG_NAME_SURROGATE != 0\n",
        "\treturn false\n",
        [],
        "a reparse tag that names another file is not a surrogate, so delete follows it",
        host="windows",
    ),
    mutant(
        "windows-remove-tree-follows-reparse",
        "gui/files/delete_windows.odin",
        "\tif tag, ok := tag_of(h); !ok || is_surrogate(tag) {\n",
        "\tif tag, ok := tag_of(h); !ok {\n",
        [],
        "remove_tree enters a link or junction put in place of the directory",
        host="windows",
    ),
    mutant(
        "windows-empty-recycle-without-drive",
        "gui/files/recycle_windows.odin",
        "\tletter, has := drive_letter(root)\n\tif !has {\n\t\treturn .Missing\n\t}\n",
        "\tletter, has := drive_letter(root)\n\thas = has || true\n",
        [],
        "empty_recycle_bin asks the shell even when the path is not a volume or bin",
        host="windows",
    ),
    mutant(
        "windows-any-folder-is-the-bin",
        "gui/files/recycle_windows.odin",
        "\tif dir == \"\" || !recycle_dir_at(rest) {\n\t\treturn 0, false\n\t}\n\treturn letter, true\n",
        "\treturn letter, true\n",
        [],
        "drive_letter accepts a folder that is not the Recycle Bin",
        host="windows",
    ),
]


def snippet_status(text, old):
    count = text.count(old)
    if count == 1:
        return "ok"
    if count == 0:
        return "missing"
    return "ambiguous:%d" % count


def apply_snippet(text, old, new):
    status = snippet_status(text, old)
    if status != "ok":
        raise ValueError(status)
    return text.replace(old, new, 1)


def classify(compile_code, run_code, text, timed_out, strict_skip):
    """Map a build and a run to one outcome. Tests that did not run are not kills."""
    if timed_out:
        return "timeout"
    if compile_code is None:
        return "harness_error"
    if compile_code != 0:
        return "compile_failure"
    if run_code is None:
        return "harness_error"
    started = "Starting test runner" in text
    finished = FINISHED.search(text)
    count = int(finished.group(1)) if finished else 0
    skipped = "skipped:" in text
    if "unshare:" in text and not started:
        return "harness_error"
    if run_code == 0:
        if not started or count < 1:
            return "not_executed"
        if strict_skip and skipped:
            return "not_executed"
        return "survived"
    if started or finished:
        return "killed"
    return "harness_error"


def hash_tree(root, dirs):
    digest = hashlib.sha256()
    for rel in dirs:
        base = os.path.join(root, rel)
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in dirnames if d not in (".git", "build")]
            for name in sorted(filenames):
                if not name.endswith(".odin"):
                    continue
                path = os.path.join(dirpath, name)
                digest.update(os.path.relpath(path, root).encode())
                with open(path, "rb") as fh:
                    digest.update(fh.read())
    return digest.hexdigest()


def copy_fixture(root):
    dest = tempfile.mkdtemp(prefix="leita-mut-756-")

    def ignore(path, names):
        if os.path.abspath(path) == os.path.abspath(root):
            return {"build", ".git", "jm"}
        return set()

    os.rmdir(dest)
    shutil.copytree(root, dest, symlinks=True, ignore=ignore)
    return dest


def odin_argv(odin, fixture, jm, pkg, tests, out):
    cmd = [
        odin,
        "build",
        pkg,
        "-build-mode:test",
        "-debug",
        "-vet",
        "-strict-style",
        "-collection:jm=" + jm,
        "-define:LEITA_VERSION=dev",
        "-define:LEITA_SHORT=le",
        "-define:LEITA_YEAR=2026",
        "-out:" + out,
    ]
    if tests:
        cmd.append("-define:ODIN_TEST_NAMES=" + ",".join(tests))
    return cmd


def run_captured(cmd, cwd, env, timeout):
    try:
        proc = subprocess.run(
            cmd,
            cwd=cwd,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=timeout,
        )
        return proc.returncode, proc.stdout, False
    except subprocess.TimeoutExpired as exc:
        out = exc.stdout or ""
        if isinstance(out, bytes):
            out = out.decode("utf-8", "replace")
        return None, out + "\nTIMEOUT\n", True


def run_suite(odin, fixture, jm, suite_name, suite, timeout, log_path):
    out = os.path.join(fixture, ".mut-out-" + suite_name)
    cmd = odin_argv(odin, fixture, jm, suite["pkg"], suite["tests"], out)
    code, text, timed = run_captured(cmd, fixture, os.environ.copy(), timeout)

    run_code, run_text = None, ""
    if code == 0 and not timed:
        env = os.environ.copy()
        if suite["mount"]:
            env["LEITA_MOUNT_TEST"] = "1"
            run_cmd = ["unshare", "--user", "--map-root-user", "--mount", out]
        else:
            run_cmd = [out]
        run_code, run_text, run_timed = run_captured(run_cmd, fixture, env, timeout)
        timed = timed or run_timed
        text = text + "\n" + run_text

    kind = classify(code, run_code, text, timed, suite["mount"])
    finished = FINISHED.search(text)
    record = {
        "suite": suite_name,
        "kind": kind,
        "compile_code": code,
        "run_code": run_code,
        "finished": int(finished.group(1)) if finished else 0,
        "skipped": "skipped:" in text,
        "timed_out": timed,
    }

    if log_path:
        os.makedirs(os.path.dirname(log_path), exist_ok=True)
        with open(log_path, "w", encoding="utf-8") as fh:
            fh.write(text)
    return record


def restore(path, original):
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(original)
    with open(path, encoding="utf-8", newline="") as fh:
        got = fh.read()
    if got != original:
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(original)
        with open(path, encoding="utf-8", newline="") as fh:
            got = fh.read()
    if got != original:
        raise RuntimeError("restore failed for " + path)
    return True


def combine(parts):
    rank = {
        "killed": 6,
        "timeout": 5,
        "harness_error": 4,
        "compile_failure": 3,
        "not_executed": 2,
        "survived": 1,
    }
    if not parts:
        return "harness_error"
    return max(parts, key=lambda item: rank[item])


def check_manifest(root):
    errors = []
    seen = set()
    for spec in MUTANTS:
        if spec["id"] in seen:
            errors.append(spec["id"] + " duplicated id")
        seen.add(spec["id"])
        path = os.path.join(root, spec["file"])
        if not os.path.isfile(path):
            errors.append(spec["id"] + " missing file")
            continue
        with open(path, encoding="utf-8", newline="") as fh:
            text = fh.read()
        status = snippet_status(text, spec["old"])
        if status != "ok":
            errors.append(spec["id"] + " " + status)
        if spec["new"] == spec["old"]:
            errors.append(spec["id"] + " no change")
        for suite in spec["suites"]:
            if suite not in SUITES:
                errors.append(spec["id"] + " unknown suite " + suite)
        if spec["host"] == "linux" and not spec["suites"]:
            errors.append(spec["id"] + " linux mutant has no suite")
    return errors


def execute_mutant(spec, fixture, odin, jm, timeout, log_dir):
    path = os.path.join(fixture, spec["file"])
    with open(path, encoding="utf-8", newline="") as fh:
        original = fh.read()
    if spec["host"] != "linux":
        return {
            "id": spec["id"],
            "file": spec["file"],
            "host": spec["host"],
            "kind": "not_executed",
            "why": spec["why"],
            "detail": "not executed: this host is %s and the file is %s-only; snippet checked, source not modified" % (HOST, spec["host"]),
            "suites": [],
        }
    try:
        mutated = apply_snippet(original, spec["old"], spec["new"])
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(mutated)

        parts = []
        for name in spec["suites"]:
            log_path = os.path.join(log_dir, spec["id"] + "-" + name + ".log") if log_dir else ""
            record = run_suite(odin, fixture, jm, name, SUITES[name], timeout, log_path)
            parts.append(record)
            if record["kind"] in ("killed", "compile_failure", "timeout", "harness_error"):
                break
        kind = combine(item["kind"] for item in parts)
        return {
            "id": spec["id"],
            "file": spec["file"],
            "host": spec["host"],
            "kind": kind,
            "why": spec["why"],
            "suites": parts,
        }
    finally:
        restore(path, original)


def baseline(fixture, odin, jm, timeout, log_dir):
    rows = []
    for name, suite in SUITES.items():
        # Mount suites are part of the safety claim. A skip here stops the run.
        row = run_suite(odin, fixture, jm, name, suite, timeout, os.path.join(log_dir, "baseline-" + name + ".log"))
        rows.append(row)
    return rows


def write_reports(evidence, payload):
    os.makedirs(evidence, exist_ok=True)
    json_path = os.path.join(evidence, "mutation-report.json")
    md_path = os.path.join(evidence, "mutation-report.md")
    with open(json_path, "w", encoding="utf-8") as fh:
        json.dump(payload, fh, indent=2)
        fh.write("\n")

    counts = payload["counts"]
    lines = [
        "# Mutation report",
        "",
        "Host %s. Checkout %s was not written (sha256 %s)." % (payload["host"], payload["root"], payload["worktree_sha256"]),
        "",
        "Killed %d, survived %d, compile_failure %d, not_executed %d, timeout %d, harness_error %d."
        % (
            counts["killed"],
            counts["survived"],
            counts["compile_failure"],
            counts["not_executed"],
            counts["timeout"],
            counts["harness_error"],
        ),
        "",
        "A kill is a test binary that started and exited non-zero. A compile failure is odin build before any test ran. not_executed includes Windows-only snippets and any suite that skipped or finished zero tests.",
        "",
    ]
    if payload["survivors"]:
        lines.append("## Survivors")
        lines.append("")
        for row in payload["survivors"]:
            lines.append("- `%s` %s — %s" % (row["id"], row["file"], row["why"]))
        lines.append("")
    lines.append("## Not executed")
    lines.append("")
    for row in payload["not_executed"]:
        detail = row.get("detail") or row["why"]
        lines.append("- `%s` %s — %s" % (row["id"], row["file"], detail))
    lines.append("")

    with open(md_path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))
    return json_path, md_path


def main(argv):
    parser = argparse.ArgumentParser(description="Run the focused Odin mutation manifest.")
    parser.add_argument("--root", default=os.getcwd())
    parser.add_argument("--evidence", required=True)
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--timeout", type=int, default=180)
    parser.add_argument("--only", default="")
    args = parser.parse_args(argv)

    root = os.path.abspath(args.root)
    errors = check_manifest(root)
    if errors:
        for err in errors:
            print("manifest: " + err, file=sys.stderr)
        return 2

    specs = MUTANTS
    if args.only:
        want = set(args.only.split(","))
        specs = [spec for spec in MUTANTS if spec["id"] in want]
        missing = want - {spec["id"] for spec in specs}
        if missing:
            print("unknown mutant " + ",".join(sorted(missing)), file=sys.stderr)
            return 2

    if args.list:
        for spec in specs:
            print("%s\t%s\t%s" % (spec["id"], spec["host"], ",".join(spec["suites"]) or "-"))
        print("%d mutants" % len(specs))
        return 0

    watched = ["reclaim", "gui/files", "walk", "licence"]
    before = hash_tree(root, watched)
    odin = os.environ.get("ODIN", "odin")
    jm = os.path.join(root, "jm")
    log_dir = os.path.join(args.evidence, "logs")
    os.makedirs(log_dir, exist_ok=True)
    fixture = copy_fixture(root)
    fixtures = [fixture]
    local = threading.local()
    lock = threading.Lock()

    def thread_fixture():
        if getattr(local, "fixture", None):
            return local.fixture
        made = copy_fixture(root)
        with lock:
            fixtures.append(made)
        local.fixture = made
        return made

    try:
        print("baseline", flush=True)
        base_rows = baseline(fixture, odin, jm, args.timeout, log_dir)
        bad = [row for row in base_rows if row["kind"] != "survived"]
        if bad:
            payload = {
                "host": HOST,
                "root": root,
                "worktree_sha256": before,
                "worktree_unchanged": hash_tree(root, watched) == before,
                "baseline": base_rows,
                "counts": {},
                "mutants": [],
                "survivors": [],
                "not_executed": [],
                "stopped": "baseline did not survive",
            }
            write_reports(args.evidence, payload)
            for row in bad:
                print("baseline %s %s" % (row["suite"], row["kind"]), flush=True)
            return 1
        for row in base_rows:
            print("baseline %s finished %s" % (row["suite"], row["finished"]), flush=True)

        results = []
        linux = [spec for spec in specs if spec["host"] == "linux"]
        other = [spec for spec in specs if spec["host"] != "linux"]
        for spec in other:
            results.append(execute_mutant(spec, fixture, odin, jm, args.timeout, log_dir))

        def job(spec):
            return execute_mutant(spec, thread_fixture(), odin, jm, args.timeout, log_dir)

        harness_run = 0
        if args.jobs <= 1:
            for spec in linux:
                row = job(spec)
                results.append(row)
                print("%s %s" % (row["kind"], row["id"]), flush=True)
                if row["kind"] == "harness_error":
                    harness_run += 1
                    if harness_run >= 3:
                        break
                else:
                    harness_run = 0
        else:
            with ThreadPoolExecutor(max_workers=args.jobs) as pool:
                futures = [pool.submit(job, spec) for spec in linux]
                for fut in as_completed(futures):
                    row = fut.result()
                    results.append(row)
                    print("%s %s" % (row["kind"], row["id"]), flush=True)

        after = hash_tree(root, watched)
        counts = {kind: 0 for kind in ("killed", "survived", "compile_failure", "not_executed", "timeout", "harness_error")}
        for row in results:
            counts[row["kind"]] = counts.get(row["kind"], 0) + 1
        payload = {
            "host": HOST,
            "root": root,
            "odin": odin,
            "worktree_sha256": before,
            "worktree_unchanged": before == after,
            "baseline": base_rows,
            "counts": counts,
            "mutants": results,
            "survivors": [row for row in results if row["kind"] == "survived"],
            "not_executed": [row for row in results if row["kind"] == "not_executed"],
            "compile_failures": [row["id"] for row in results if row["kind"] == "compile_failure"],
            "timeouts": [row["id"] for row in results if row["kind"] == "timeout"],
            "harness_errors": [row["id"] for row in results if row["kind"] == "harness_error"],
        }

        json_path, _ = write_reports(args.evidence, payload)
        print("report " + json_path)
        print("unchanged" if payload["worktree_unchanged"] else "WORKTREE CHANGED")
        print(
            "killed=%d survived=%d compile_failure=%d not_executed=%d timeout=%d harness_error=%d"
            % (
                counts["killed"],
                counts["survived"],
                counts["compile_failure"],
                counts["not_executed"],
                counts["timeout"],
                counts["harness_error"],
            )
        )
        return 0 if payload["worktree_unchanged"] else 2
    finally:
        for made in fixtures:
            shutil.rmtree(made, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
