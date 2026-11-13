#+build windows
package walk

import "core:mem"
import "core:strings"
import win "core:sys/windows"
import "core:unicode/utf16"

import "../kstat"
import "../scan"

foreign import ntdll "system:ntdll.lib"

/*
Read one directory with the calls the work actually needs.

The reader this replaces went through core:os, whose File_Info carries an entry's
length and no allocation or link count, so the on-disk figure was guessed by rounding
the length up to a block and every name of a hard-linked file was charged in full. This is the
reader leita falls back to whenever the MFT cannot be read: no administrator rights,
or a volume that is not NTFS.

One handle on the directory answers most of it. GetFileInformationByHandleEx with
FileIdExtdDirectoryInfo hands back a buffer of entries per call, each with its length,
its allocation, its attributes, its reparse tag and its 128-bit file id, so a
directory costs one call per buffer. The one thing no directory listing carries is
the link count, so on a volume that can hold hard links each file is asked about by
name, relative to the open directory, with NtQueryInformationByName: one call per
file, as statx is on Linux, and no handle opened and closed around it. A volume that
cannot hold hard links, FAT and exFAT, is never asked.

Its answer is preferred to the listing's for the size as well: NTFS updates the copy
of a file's sizes in its directory lazily, and only under the name the file was last
reached by, so another name of a hard-linked file can carry stale figures. The
allocation it reports is what the volume set aside for the file's unnamed stream; a
compressed or sparse file asks once more for what it actually occupies, which is
what GetCompressedFileSizeW reports, since only that leaves out the holes and the
compressed-away clusters.
*/
@(private)
read_dir :: proc(d: Dir, w: ^Worker) -> (nodes, bytes: u64, ok: bool) {
	nodes, bytes, ok = list_dir(d, w)
	// After the children are queued and the directory is closed, since Windows will
	// not rename a directory held open, and before any child is opened.
	if ok && w.after_list != nil {
		w.after_list(d.path, w.after_list_data)
	}
	return
}

@(private = "file")
list_dir :: proc(d: Dir, w: ^Worker) -> (nodes, bytes: u64, ok: bool) {
	s := &w.scratch
	base, extended_ok := extended(d.path, s)
	if !extended_ok {
		mark_unread(w, d.index, .Other)
		return 0, 0, false
	}
	wide, wide_ok := widen(base, &s.wide)
	if !wide_ok {
		w.err = .Out_Of_Memory
		return 0, 0, false
	}
	// Not FILE_FLAG_OPEN_REPARSE_POINT, for the reason the Linux reader gives: the
	// queue holds a junction or a symlink only when the caller asked for those to be
	// followed. A path past UNICODE_PATH_MAX cannot be one CreateFileW, so it is
	// opened a piece at a time; anything shorter stays that one call.
	dir, reason, oom := open_for_list(base, wide, &s.wide)
	if oom {
		w.err = .Out_Of_Memory
		return 0, 0, false
	}
	if dir == win.INVALID_HANDLE_VALUE {
		mark_unread(w, d.index, reason)
		return 0, 0, false
	}
	defer win.CloseHandle(dir)

	// Not following links, the directory the path opened must be the one its parent
	// listed. CreateFileW follows a junction or a symlink in any component, so a
	// directory or an ancestor replaced by one since the listing would lead
	// elsewhere, to a directory with another id.
	own: win.FILE_ID_INFO
	known := !w.follow && bool(win.GetFileInformationByHandleEx(dir, .FileIdInfo, &own, size_of(own)))
	if d.identified {
		id := transmute([2]u64)own.FileId
		if !known || own.VolumeSerialNumber != d.listed[0] || id != {d.listed[1], d.listed[2]} {
			mark_unread(w, d.index, .Changed if known else .Other)
			return 0, 0, false
		}
	}

	// Following links, the directories on the way down are kept, as on Linux
	// (follow_link in mounts_linux.odin), and a directory already among them is
	// a loop of links: the link that led here stays the link it is, unread.
	below: ^Ancestor
	if w.follow {
		if id, found := directory_id(dir); found {
			if on_path(d.ancestors, id) {
				return 0, 0, true
			}
			below = push(w, id, d.ancestors, ancestry(w)) or_return
		}
	}

	vol, vol_ok := volume_of(dir, s)
	if !vol_ok {
		w.err = .Out_Of_Memory
		return 0, 0, false
	}

	// Eight-byte aligned, as the entries in it are, and the size the other readers
	// give their listing calls.
	buf: [32 * mem.Kilobyte / size_of(u64)]u64
	class := Restart_Class[s.volumes[vol].listing]
	for {
		if !win.GetFileInformationByHandleEx(dir, class, &buf, size_of(buf)) {
			err := win.GetLastError()
			if err == win.ERROR_NO_MORE_FILES {
				break
			}
			// A filesystem that does not answer the extended class refuses it on the
			// first call, before anything was listed, and the walk falls back to the
			// full class, which carries the sizes without the id.
			refused :=
				err == win.ERROR_INVALID_PARAMETER ||
				err == ERROR_INVALID_LEVEL ||
				err == win.ERROR_NOT_SUPPORTED
			if refused && nodes == 0 && s.volumes[vol].listing == .Extended {
				s.volumes[vol].listing = .Full
				class = Restart_Class[.Full]
				continue
			}
			mark_unread(w, d.index, unread_windows_error(err))
			return nodes, bytes, false
		}
		class = Next_Class[s.volumes[vol].listing]

		at := 0
		for {
			l := entry_at(buf[:], at, s.volumes[vol].listing)
			if !kstat.is_dot(l.name) {
				e, described := describe(dir, l, s.volumes[vol], s)
				if !described {
					w.err = .Out_Of_Memory
					return nodes, bytes, false
				}
				index, descend, charged, recorded := record(w, d.index, e)
				if !recorded {
					return nodes, bytes, false
				}
				if descend {
					child, join_err := join(base, e.name, w.allocator)
					if join_err != nil {
						w.err = .Out_Of_Memory
						return nodes, bytes, false
					}
					pending := pending_dir(index, child, l, own if known else nil)
					pending.ancestors = below
					append(&w.found, pending)
				}
				nodes += 1
				bytes += charged
			}
			if l.next == 0 {
				break
			}
			at += int(l.next)
		}
	}
	return nodes, bytes, true
}

/*
The directory a listing found, to be opened later. `parent` is the volume and id of
the directory listing it, nil when that was not asked. A listing without ids, on a
volume that refused the extended class, leaves the child unchecked.
*/
@(private = "file")
pending_dir :: proc(index: u32, path: string, l: Dir_Entry, parent: Maybe(win.FILE_ID_INFO)) -> Dir {
	d := Dir {
		index = index,
		path  = path,
	}
	if own, known := parent.?; known && l.has_id {
		d.listed = {own.VolumeSerialNumber, l.id[0], l.id[1]}
		d.identified = true
	}
	return d
}

/*
One listed entry as either listing class describes it. The name is a view into the
buffer the listing landed in, which the next call overwrites.

The full-directory class carries no file id, and in place of the reparse tag it
carries the size of the extended attributes. FindFirstFile hands that field back as
WIN32_FIND_DATAW.dwReserved0, which is documented as the reparse tag whenever the
entry is a reparse point.
*/
@(private = "file")
Dir_Entry :: struct {
	next:       u32,
	attributes: u32,
	tag:        u32,
	allocated:  i64,
	length:     i64, // EndOfFile: the bytes of data, as against the space set aside for them
	id:         [2]u64, // low half, high half
	has_id:     bool,
	name:       []u16,
}

@(private = "file")
entry_at :: proc(buf: []u64, at: int, listing: Listing) -> (l: Dir_Entry) {
	raw := ([^]u8)(raw_data(buf))[at:]
	switch listing {
	case .Extended:
		info := (^File_Id_Extd_Dir_Info)(raw)
		l = {
			next       = info.next_entry_offset,
			attributes = info.file_attributes,
			tag        = info.reparse_point_tag,
			allocated  = info.allocation_size,
			length     = info.end_of_file,
			id         = info.file_id,
			has_id     = true,
			name       = ([^]u16)(
				raw[size_of(File_Id_Extd_Dir_Info):],
			)[:info.file_name_length / 2],
		}
	case .Full:
		info := (^kstat.File_Full_Dir_Info)(raw)
		l = {
			next       = info.next_entry_offset,
			attributes = info.file_attributes,
			tag        = info.ea_size,
			allocated  = info.allocation_size,
			length     = info.end_of_file,
			name       = ([^]u16)(raw[kstat.FULL_DIR_NAME_OFFSET:])[:info.file_name_length / 2],
		}
	}
	if l.attributes & win.FILE_ATTRIBUTE_REPARSE_POINT == 0 {
		l.tag = 0
	}
	return l
}

/*
Turn a listed entry into what the tree records.

A reparse point whose tag is a name surrogate stands for something elsewhere, as a
symlink does: a symlink, a junction, or another volume mounted on a directory. The
first two are links, walked only when the caller asked for links to be followed. A
mounted volume is recorded as the directory it appears to be but never walked, as
the macOS reader treats a mount point, so a scan stays on the volume it started on.
Any other reparse point, a cloud placeholder or a deduplicated file, is the file or
directory it says it is, which is also how the MFT reader finds it.

A file stored inside its MFT record occupies no clusters of its own. The MFT reader
charges it the length of its data, so a directory of small files does not read as
empty, and this must charge the same number for the two engines to agree. NTFS
allocates a non-resident stream in whole clusters, so an allocation that is not a
whole number of them is a resident one. The system reports that allocation rounded
up to 8 bytes (104 for 100 bytes of data, seen on windows-latest in the survey fill
test), so the file is charged its EndOfFile instead, which is the 100.

Not ok only when the name would not fit in memory.
*/
@(private = "file")
describe :: proc(dir: win.HANDLE, l: Dir_Entry, vol: Volume, s: ^Scratch) -> (e: Entry, ok: bool) {
	e.name = narrow(l.name, &s.name) or_return
	directory := l.attributes & win.FILE_ATTRIBUTE_DIRECTORY != 0
	if l.tag & kstat.IO_REPARSE_TAG_NAME_SURROGATE != 0 {
		if directory && l.tag == win.IO_REPARSE_TAG_MOUNT_POINT && is_volume_mount(dir, l.name) {
			e.directory = true
			e.mount = true
		} else {
			e.symlink = true
		}
		return e, true
	}
	if directory {
		e.directory = true
		return e, true
	}

	allocated, length := l.allocated, l.length
	links_known := false
	known_links: u32
	if vol.hard_links {
		if info, asked := standard_info(dir, l.name); asked {
			allocated = i64(info.AllocationSize)
			length = i64(info.EndOfFile)
			// Without the file's id there is no telling its names apart from another
			// file's, so it is charged as though it had one name.
			if info.NumberOfLinks > 1 && l.has_id {
				e.links = info.NumberOfLinks
				known_links = e.links
				links_known = true
				e.id = {
					device = vol.serial,
					inode  = l.id[0],
					upper  = l.id[1],
				}
			} else if info.NumberOfLinks <= 1 {
				known_links = u32(info.NumberOfLinks)
				links_known = true
			}
		}
	}
	logical := u64(max(length, 0))
	reported := u64(max(allocated, 0))
	occupied: u64
	occupied_known := false
	compressed := l.attributes & (win.FILE_ATTRIBUTE_COMPRESSED | win.FILE_ATTRIBUTE_SPARSE_FILE) != 0
	if compressed {
		if got, asked := compressed_size(dir, l.name); asked {
			occupied = u64(max(got, 0))
			occupied_known = true
		}
	}
	e.disk, e.account = windows_account({
		logical = logical,
		reported_allocation = reported,
		occupied = occupied,
		occupied_known = occupied_known,
		compressed_or_sparse = compressed,
		cluster = vol.cluster,
		ntfs = vol.ntfs,
		links = known_links,
		links_known = links_known,
	})
	return e, true
}

// What NtQueryInformationByName says of a file named relative to an open directory:
// its link count and allocation, asked without opening it. Falls back to opening the
// file where the call is refused.
@(private = "file")
standard_info :: proc(dir: win.HANDLE, name: []u16) -> (info: win.FILE_STANDARD_INFO, ok: bool) {
	us := counted(name)
	oa := relative(dir, &us)
	iosb: win.IO_STATUS_BLOCK
	status := NtQueryInformationByName(&oa, &iosb, &info, size_of(info), .FileStandardInformation)
	if status >= 0 {
		return info, true
	}
	f := open_relative(dir, name, FILE_NON_DIRECTORY_FILE) or_return
	defer win.CloseHandle(f)
	status = win.NtQueryInformationFile(f, &iosb, &info, size_of(info), .FileStandardInformation)
	return info, status >= 0
}

// What a compressed or sparse file occupies, which is what GetCompressedFileSizeW
// reports: the clusters actually allocated, holes and compressed-away space left out.
@(private = "file")
compressed_size :: proc(dir: win.HANDLE, name: []u16) -> (occupied: i64, ok: bool) {
	f := open_relative(dir, name, FILE_NON_DIRECTORY_FILE) or_return
	defer win.CloseHandle(f)
	info: File_Compression_Information
	iosb: win.IO_STATUS_BLOCK
	status := win.NtQueryInformationFile(
		f,
		&iosb,
		&info,
		size_of(info),
		.FileCompressionInformation,
	)
	return info.compressed_file_size, status >= 0
}

/*
Whether a mount-point reparse point is another volume mounted here rather than a
junction. Both carry the same tag; a mounted volume's target is the volume itself,
\??\Volume{guid}\, where a junction's is a path. Rare enough that opening it to ask
costs nothing worth counting.
*/
@(private = "file")
is_volume_mount :: proc(dir: win.HANDLE, name: []u16) -> bool {
	f, opened := open_relative(dir, name, kstat.FILE_DIRECTORY_FILE)
	if !opened {
		return false
	}
	defer win.CloseHandle(f)
	buf: [win.MAXIMUM_REPARSE_DATA_BUFFER_SIZE / size_of(u32)]u32
	returned: win.DWORD
	if !win.DeviceIoControl(
		f,
		win.FSCTL_GET_REPARSE_POINT,
		nil,
		0,
		&buf,
		size_of(buf),
		&returned,
		nil,
	) {
		return false
	}
	raw := ([^]u8)(&buf)[:returned]
	header :: int(size_of(win.REPARSE_DATA_BUFFER))
	mount  :: int(offset_of(win.MOUNT_POINT_REPARSE_BUFFER, PathBuffer))
	if len(raw) < header + mount {
		return false
	}
	rdb := (^win.REPARSE_DATA_BUFFER)(&raw[0])
	if rdb.ReparseTag != win.IO_REPARSE_TAG_MOUNT_POINT {
		return false
	}
	mp := (^win.MOUNT_POINT_REPARSE_BUFFER)(&raw[header])
	start := header + mount + int(mp.SubstituteNameOffset)
	length := int(mp.SubstituteNameLength)
	if start + length > len(raw) {
		return false
	}
	target := ([^]u16)(&raw[start])[:length / 2]
	prefix := VOLUME_PREFIX
	if len(target) < len(prefix) {
		return false
	}
	for i in 0 ..< len(prefix) {
		if target[i] != u16(prefix[i]) {
			return false
		}
	}
	return true
}

@(private = "file")
VOLUME_PREFIX :: `\??\Volume{`

// Open an entry of `dir` by its name to read its attributes: the entry itself, never
// what a reparse point names.
@(private = "file")
open_relative :: proc(dir: win.HANDLE, name: []u16, options: u32) -> (f: win.HANDLE, ok: bool) {
	us := counted(name)
	oa := relative(dir, &us)
	iosb: win.IO_STATUS_BLOCK
	status := win.NtCreateFile(
		&f,
		win.FILE_READ_ATTRIBUTES | win.SYNCHRONIZE,
		&oa,
		&iosb,
		nil,
		0,
		win.FILE_SHARE_READ | win.FILE_SHARE_WRITE | win.FILE_SHARE_DELETE,
		FILE_OPEN,
		options | kstat.FILE_OPEN_REPARSE_POINT | kstat.FILE_SYNCHRONOUS_IO_NONALERT,
		nil,
		0,
	)
	return f, status >= 0
}

@(private = "file")
counted :: proc(name: []u16) -> win.UNICODE_STRING {
	n := u16(len(name) * size_of(u16))
	return {Length = n, MaximumLength = n, Buffer = raw_data(name)}
}

// A name relative to an open directory. Matched exactly, since it is the name the
// directory listed, which matters in a directory that tells case apart.
@(private = "file")
relative :: proc(dir: win.HANDLE, name: ^win.UNICODE_STRING) -> win.OBJECT_ATTRIBUTES {
	return {Length = size_of(win.OBJECT_ATTRIBUTES), RootDirectory = dir, ObjectName = name}
}

/*
The directory at path, for listing. wide is path as UTF-16, already in buf.

A path of at most UNICODE_PATH_MAX units is one CreateFileW, as every directory
was. A longer path does not fit in the UNICODE_STRING CreateFileW builds, so it
is opened a piece at a time (open_pieces). A failure of that chain is unread,
not denied: the path was the obstacle, and nothing under the directory is
charged because it is not listed. denied is set only when CreateFileW refuses
a path it could hold for want of permission. oom is a buffer that would not grow.
*/
@(private = "file")
open_for_list :: proc(
	path: string,
	wide: win.wstring,
	buf: ^[dynamic]u16,
) -> (
	dir: win.HANDLE,
	reason: scan.Unread_Reason,
	oom: bool,
) {
	if wide_units(buf[:]) <= UNICODE_PATH_MAX {
		dir = create_directory(wide)
		if dir == win.INVALID_HANDLE_VALUE {
			reason = unread_windows_error(win.GetLastError())
		}
		return dir, reason, false
	}
	dir, oom = open_pieces(path, buf)
	return dir, .Other, oom
}

// create_directory opens path the way list_dir always opened a directory.
// BACKUP_SEMANTICS is what lets CreateFileW open a directory at all.
@(private = "file")
create_directory :: proc(path: win.wstring) -> win.HANDLE {
	return win.CreateFileW(
		path,
		win.FILE_LIST_DIRECTORY | win.FILE_READ_ATTRIBUTES | win.SYNCHRONIZE,
		win.FILE_SHARE_READ | win.FILE_SHARE_WRITE | win.FILE_SHARE_DELETE,
		nil,
		win.OPEN_EXISTING,
		win.FILE_FLAG_BACKUP_SEMANTICS,
		nil,
	)
}

/*
A directory whose path does not fit in one UNICODE_STRING, opened a piece at a
time. Each piece is at most UNICODE_PATH_MAX UTF-16 units and ends on a
separator (next_wide_piece). The first is an absolute path CreateFileW opens.
Each later piece is opened from the handle the one before it left, then that
handle is closed.

Only a directory past the limit takes this, so an ordinary tree makes the one
CreateFileW it always did. The ancestors are closed before this returns, and
list_dir closes the directory it lists before its children are opened, so no
directory stays open across a later rename. Not a handle when a piece cannot
be cut or will not open; oom when a piece's buffer would not grow.
*/
@(private = "file")
open_pieces :: proc(path: string, buf: ^[dynamic]u16) -> (h: win.HANDLE, oom: bool) {
	at := win.INVALID_HANDLE_VALUE
	owned := false
	rest := path
	for {
		piece, after, cut := next_wide_piece(rest, UNICODE_PATH_MAX)
		if !cut {
			close_owned(at, owned)
			return win.INVALID_HANDLE_VALUE, false
		}
		next, failed, out := open_piece(at, owned, piece, buf)
		close_owned(at, owned)
		if out {
			return win.INVALID_HANDLE_VALUE, true
		}
		if failed {
			return win.INVALID_HANDLE_VALUE, false
		}
		if after == "" {
			return next, false
		}
		at, owned, rest = next, true, after
	}
}

// The first piece is absolute, so CreateFileW opens it. A later piece is
// relative to the directory the previous piece opened.
@(private = "file")
open_piece :: proc(
	parent: win.HANDLE,
	owned: bool,
	piece: string,
	buf: ^[dynamic]u16,
) -> (
	h: win.HANDLE,
	failed, oom: bool,
) {
	wide, ok := widen(piece, buf)
	if !ok {
		return win.INVALID_HANDLE_VALUE, true, true
	}
	units := wide_units(buf[:])
	if units == 0 || units > UNICODE_PATH_MAX {
		return win.INVALID_HANDLE_VALUE, true, false
	}
	if !owned {
		h = create_directory(wide)
		return h, h == win.INVALID_HANDLE_VALUE, false
	}
	h = open_relative_directory(parent, buf[:units])
	return h, h == win.INVALID_HANDLE_VALUE, false
}

@(private = "file")
close_owned :: proc(h: win.HANDLE, owned: bool) {
	if owned {
		win.CloseHandle(h)
	}
}

// Open the relative path name from dir, with the options CreateFileW uses for
// FILE_FLAG_BACKUP_SEMANTICS and no FILE_FLAG_OVERLAPPED (kernelbase
// CreateFileW): backup intent, synchronous, case-insensitive, and not
// FILE_OPEN_REPARSE_POINT, so a junction is followed as the single call follows
// one. The id check in list_dir still refuses a directory swapped for a link.
@(private = "file")
open_relative_directory :: proc(dir: win.HANDLE, name: []u16) -> win.HANDLE {
	if len(name) == 0 || len(name) > UNICODE_PATH_MAX {
		return win.INVALID_HANDLE_VALUE
	}
	us := counted(name)
	oa := relative(dir, &us)
	oa.Attributes = OBJ_CASE_INSENSITIVE
	h: win.HANDLE
	iosb: win.IO_STATUS_BLOCK
	status := win.NtCreateFile(
		&h,
		win.FILE_LIST_DIRECTORY | win.FILE_READ_ATTRIBUTES | win.SYNCHRONIZE,
		&oa,
		&iosb,
		nil,
		0,
		win.FILE_SHARE_READ | win.FILE_SHARE_WRITE | win.FILE_SHARE_DELETE,
		FILE_OPEN,
		FILE_OPEN_FOR_BACKUP_INTENT | kstat.FILE_SYNCHRONOUS_IO_NONALERT,
		nil,
		0,
	)
	if status < 0 || h == nil {
		return win.INVALID_HANDLE_VALUE
	}
	return h
}

// How many UTF-16 units are in buf before the NUL widen writes.
@(private = "file")
wide_units :: proc(buf: []u16) -> int {
	n := 0
	for n < len(buf) && buf[n] != 0 {
		n += 1
	}
	return n
}

/*
What a reader needs to know of the volume a directory is on, kept per worker by
serial number, so it is asked once per volume rather than once per directory.

`listing` starts at the extended class and falls back to the full one the first time
the volume refuses it. `cluster` is its allocation unit. `hard_links` is whether a
file on it can have more than one name; FAT and exFAT cannot, and their files are
never asked about one at a time.
*/
@(private = "file")
Volume :: struct {
	serial:     u64,
	cluster:    u64,
	hard_links: bool,
	ntfs:       bool,
	listing:    Listing,
}

@(private = "file")
Listing :: enum {
	Extended,
	Full,
}

@(private = "file")
Restart_Class := [Listing]win.FILE_INFO_BY_HANDLE_CLASS {
	.Extended = .FileIdExtdDirectoryRestartInfo,
	.Full     = .FileFullDirectoryRestartInfo,
}

@(private = "file")
Next_Class := [Listing]win.FILE_INFO_BY_HANDLE_CLASS {
	.Extended = .FileIdExtdDirectoryInfo,
	.Full     = .FileFullDirectoryInfo,
}

/*
Which of the worker's known volumes `dir` is on, learning a new one if need be. The
serial is asked every time, since a followed junction can lead anywhere; the rest
only the first time the serial is seen. A volume that will not say is taken as one
that can hold hard links and charged what it reports allocated, which is the safe
reading of both. Not ok only when there is no room to remember it.
*/
@(private = "file")
volume_of :: proc(dir: win.HANDLE, s: ^Scratch) -> (index: int, ok: bool) {
	iosb: win.IO_STATUS_BLOCK
	serial: u64
	// The volume's label follows the fixed part, and the buffer leaves room for the
	// longest one a volume may have.
	volume: [128]u64
	status := NtQueryVolumeInformationFile(
		dir,
		&iosb,
		&volume,
		size_of(volume),
		.FileFsVolumeInformation,
	)
	if status >= 0 {
		serial = u64((^File_Fs_Volume_Information)(&volume).volume_serial_number)
	}
	for v, i in s.volumes {
		if v.serial == serial {
			return i, true
		}
	}

	v := Volume {
		serial     = serial,
		hard_links = true,
	}
	attribute: [64]u64
	status = NtQueryVolumeInformationFile(
		dir,
		&iosb,
		&attribute,
		size_of(attribute),
		.FileFsAttributeInformation,
	)
	if status >= 0 {
		info := (^File_Fs_Attribute_Information)(&attribute)
		v.hard_links = info.file_system_attributes & FILE_SUPPORTS_HARD_LINKS != 0
		named := ([^]u16)(([^]u8)(&attribute)[size_of(File_Fs_Attribute_Information):])
		name := named[:min(info.file_system_name_length / 2, 8)]
		v.ntfs =
			len(name) == 4 && name[0] == 'N' && name[1] == 'T' && name[2] == 'F' && name[3] == 'S'
	}
	size: File_Fs_Size_Information
	status = NtQueryVolumeInformationFile(dir, &iosb, &size, size_of(size), .FileFsSizeInformation)
	if status >= 0 {
		v.cluster = u64(size.sectors_per_allocation_unit) * u64(size.bytes_per_sector)
	}
	if _, err := append(&s.volumes, v); err != nil {
		return 0, false
	}
	return len(s.volumes) - 1, true
}

/*
The path a directory is opened by, with the \\?\ prefix that lifts the 260-character
limit and turns off every rewriting of the path on the way to the kernel. Only the
root a walk starts from arrives without it: it is made absolute here, and every
directory found below it is joined onto the prefixed form, so is already in it.

The prefix does not lift the kernel's limit of 32,767 UTF-16 units in one
UNICODE_STRING. A directory past that is opened by open_pieces, not here.

Not ok when the path cannot be made absolute or there is no room to, either of which
the caller treats as a directory it could not open.
*/
@(private = "file")
extended :: proc(path: string, s: ^Scratch) -> (full_path: string, ok: bool) {
	if strings.has_prefix(path, `\\?\`) || strings.has_prefix(path, `\\.\`) {
		return path, true
	}
	wide := widen(path, &s.wide) or_return
	n := win.GetFullPathNameW(wide, 0, nil, nil)
	if n == 0 {
		return "", false
	}
	if resize(&s.full, int(n)) != nil {
		return "", false
	}
	n = win.GetFullPathNameW(wide, n, win.wstring(raw_data(s.full)), nil)
	if n == 0 || int(n) >= len(s.full) {
		return "", false
	}
	full := s.full[:n]
	// A drive's root keeps its separator, C:\; anything longer drops a trailing one.
	if len(full) > 3 && full[len(full) - 1] == '\\' {
		full = full[:len(full) - 1]
	}
	prefix := `\\?\`
	if len(full) >= 2 && full[0] == '\\' && full[1] == '\\' {
		prefix = `\\?\UNC\`
		full = full[2:]
	}
	clear(&s.root)
	if _, err := append(&s.root, prefix); err != nil {
		return "", false
	}
	at := len(s.root)
	if resize(&s.root, at + len(full) * 3) != nil {
		return "", false
	}
	n8 := utf16.decode_to_utf8(s.root[at:], full)
	return string(s.root[:at + n8]), true
}

// `text` as a terminated UTF-16 string, in `buf`.
@(private = "file")
widen :: proc(text: string, buf: ^[dynamic]u16) -> (win.wstring, bool) {
	// Never more UTF-16 units than UTF-8 bytes, and one for the terminator.
	if resize(buf, len(text) + 1) != nil {
		return nil, false
	}
	n := utf16.encode_string(buf[:len(text)], text)
	buf[n] = 0
	return win.wstring(raw_data(buf[:])), true
}

// `name` as UTF-8, in `buf`, which the next name overwrites. An unpaired surrogate,
// which NTFS allows in a name, becomes the replacement character.
@(private = "file")
narrow :: proc(name: []u16, buf: ^[dynamic]u8) -> (string, bool) {
	if resize(buf, len(name) * 3) != nil {
		return "", false
	}
	n := utf16.decode_to_utf8(buf[:], name)
	return string(buf[:n]), true
}

// The child's path, which a directory listing does not hand back and the queue needs.
@(private)
join :: proc(dir, name: string, allocator: mem.Allocator) -> (string, mem.Allocator_Error) {
	if strings.has_suffix(dir, `\`) {
		return strings.concatenate({dir, name}, allocator)
	}
	return strings.concatenate({dir, `\`, name}, allocator)
}

/*
Scratch is what one worker reuses from one directory to the next: the volumes it has
met, and the buffers a path or a name is converted in.
*/
@(private)
Scratch :: struct {
	volumes:  [dynamic]Volume,
	wide:     [dynamic]u16,
	full:     [dynamic]u16,
	root:     [dynamic]u8,
	name:     [dynamic]u8,
	// The chains of directories a walk that follows links keeps (Ancestor),
	// which a directory queued by this worker may be read with by another.
	ancestry: mem.Dynamic_Arena,
}

@(private)
scratch_make :: proc(allocator := context.allocator) -> Scratch {
	s: Scratch
	s.volumes = make([dynamic]Volume, allocator)
	s.wide = make([dynamic]u16, allocator)
	s.full = make([dynamic]u16, allocator)
	s.root = make([dynamic]u8, allocator)
	s.name = make([dynamic]u8, allocator)
	// Takes no memory until the first Ancestor, which only a walk that follows
	// links makes.
	mem.dynamic_arena_init(&s.ancestry, allocator, allocator)
	return s
}

@(private)
scratch_destroy :: proc(s: ^Scratch) {
	delete(s.volumes)
	delete(s.wide)
	delete(s.full)
	delete(s.root)
	delete(s.name)
	mem.dynamic_arena_destroy(&s.ancestry)
}

// The volume and file id of an open directory, as FileIdInfo gives them.
@(private = "file")
directory_id :: proc(dir: win.HANDLE) -> (id: File_Id, ok: bool) {
	info: win.FILE_ID_INFO
	if !win.GetFileInformationByHandleEx(dir, .FileIdInfo, &info, size_of(info)) {
		return {}, false
	}
	raw := transmute([2]u64)info.FileId
	return {device = u64(info.VolumeSerialNumber), inode = raw[0], upper = raw[1]}, true
}

/*
Whether `path` still names the file `id`, a file with more than one name an update's
base charged under that path. Gone is a name that no longer opens, or opens another
file; anything else, such as a refusal, is believed still there. Without asking, a
renamed payer kept the file charged to a name no longer on disk, and its new name was
an extra: the update charged the file nothing, where a walk charged it once.

The device is the 32-bit serial `describe` gives the id, the low half of FileIdInfo's.
*/
@(private)
still_names :: proc(path: string, id: File_Id) -> bool {
	buf: [dynamic]u16
	buf.allocator = context.temp_allocator
	wide, ok := widen(path, &buf)
	if !ok {
		return true
	}

	f := win.CreateFileW(
		wide,
		win.FILE_READ_ATTRIBUTES,
		win.FILE_SHARE_READ | win.FILE_SHARE_WRITE | win.FILE_SHARE_DELETE,
		nil,
		win.OPEN_EXISTING,
		win.FILE_FLAG_BACKUP_SEMANTICS | win.FILE_FLAG_OPEN_REPARSE_POINT,
		nil,
	)
	if f == win.INVALID_HANDLE_VALUE {
		switch win.GetLastError() {
		case win.ERROR_FILE_NOT_FOUND, win.ERROR_PATH_NOT_FOUND:
			return false
		}
		return true
	}
	defer win.CloseHandle(f)

	info: win.FILE_ID_INFO
	if !win.GetFileInformationByHandleEx(f, .FileIdInfo, &info, size_of(info)) {
		return true
	}

	raw := transmute([2]u64)info.FileId
	return u64(u32(info.VolumeSerialNumber)) == id.device && raw[0] == id.inode && raw[1] == id.upper
}

// The file id a walk would store for `path`, or not known when the file cannot be
// asked. The device is the 32-bit serial describe stores, the low half of FileIdInfo's.
@(private)
id_of :: proc(path: string) -> (id: File_Id, known: bool) {
	f, asked := open_by_path(path)
	if !asked || f == win.INVALID_HANDLE_VALUE {
		return {}, false
	}
	defer win.CloseHandle(f)
	info: win.FILE_ID_INFO
	if !win.GetFileInformationByHandleEx(f, .FileIdInfo, &info, size_of(info)) {
		return {}, false
	}
	raw := transmute([2]u64)info.FileId
	return {
		device = u64(u32(info.VolumeSerialNumber)),
		inode  = raw[0],
		upper  = raw[1],
	}, true
}

// Whether a listing can still reach `path` as a directory. A missing name, a file,
// or a link the walk does not follow cannot emit the base's children. A path that
// cannot be asked is conservatively treated as a directory.
@(private)
directory_present :: proc(path: string, follow: bool) -> bool {
	f, asked := open_by_path(path, follow)
	if !asked {
		return true
	}
	if f == win.INVALID_HANDLE_VALUE {
		switch win.GetLastError() {
		case win.ERROR_FILE_NOT_FOUND, win.ERROR_PATH_NOT_FOUND:
			return false
		}
		return true
	}
	defer win.CloseHandle(f)
	info: win.FILE_ATTRIBUTE_TAG_INFO
	if !win.GetFileInformationByHandleEx(f, .FileAttributeTagInfo, &info, size_of(info)) {
		return true
	}
	if !follow && info.ReparseTag & kstat.IO_REPARSE_TAG_NAME_SURROGATE != 0 {
		return false
	}
	return info.FileAttributes & win.FILE_ATTRIBUTE_DIRECTORY != 0
}

// `asked` is false when the path cannot be encoded, which is not the file being gone.
@(private)
open_by_path :: proc(path: string, follow := false) -> (handle: win.HANDLE, asked: bool) {
	buf: [dynamic]u16
	buf.allocator = context.temp_allocator
	wide, ok := widen(path, &buf)
	if !ok {
		return win.INVALID_HANDLE_VALUE, false
	}
	flags := u32(win.FILE_FLAG_BACKUP_SEMANTICS)
	if !follow {
		flags |= win.FILE_FLAG_OPEN_REPARSE_POINT
	}
	return win.CreateFileW(
		wide,
		win.FILE_READ_ATTRIBUTES,
		win.FILE_SHARE_READ | win.FILE_SHARE_WRITE | win.FILE_SHARE_DELETE,
		nil,
		win.OPEN_EXISTING,
		flags,
		nil,
	), true
}

// FILE_ID_EXTD_DIR_INFO from <winbase.h>, up to the name that follows it.
@(private = "file")
File_Id_Extd_Dir_Info :: struct {
	next_entry_offset: u32,
	file_index:        u32,
	creation_time:     i64,
	last_access_time:  i64,
	last_write_time:   i64,
	change_time:       i64,
	end_of_file:       i64,
	allocation_size:   i64,
	file_attributes:   u32,
	file_name_length:  u32,
	ea_size:           u32,
	reparse_point_tag: u32,
	file_id:           [2]u64,
}
#assert(size_of(File_Id_Extd_Dir_Info) == 88)

// FILE_COMPRESSION_INFORMATION from <ntifs.h>.
@(private = "file")
File_Compression_Information :: struct {
	compressed_file_size:   i64,
	compression_format:     u16,
	compression_unit_shift: u8,
	chunk_shift:            u8,
	cluster_shift:          u8,
	reserved:               [3]u8,
}

// FILE_FS_VOLUME_INFORMATION, FILE_FS_ATTRIBUTE_INFORMATION and
// FILE_FS_SIZE_INFORMATION from <ntifs.h>, each up to the name that follows it.
@(private = "file")
File_Fs_Volume_Information :: struct {
	volume_creation_time: i64,
	volume_serial_number: u32,
	volume_label_length:  u32,
	supports_objects:     u8,
}

@(private = "file")
File_Fs_Attribute_Information :: struct {
	file_system_attributes:        u32,
	maximum_component_name_length: i32,
	file_system_name_length:       u32,
}

@(private = "file")
File_Fs_Size_Information :: struct {
	total_allocation_units:      i64,
	available_allocation_units:  i64,
	sectors_per_allocation_unit: u32,
	bytes_per_sector:            u32,
}

@(private = "file")
Fs_Information_Class :: enum i32 {
	FileFsVolumeInformation    = 1,
	FileFsSizeInformation      = 3,
	FileFsAttributeInformation = 5,
}

@(private = "file")
ERROR_INVALID_LEVEL :: 124
@(private = "file")
FILE_SUPPORTS_HARD_LINKS :: 0x00400000
@(private = "file")
FILE_OPEN :: 1
@(private = "file")
FILE_NON_DIRECTORY_FILE :: 0x00000040
// NtCreateFile options and object attributes that CreateFileW sets for this
// open, from <winternl.h>. FILE_FLAG_BACKUP_SEMANTICS becomes backup intent
// rather than FILE_NON_DIRECTORY_FILE. OBJ_CASE_INSENSITIVE is 0x40.
@(private = "file")
FILE_OPEN_FOR_BACKUP_INTENT :: 0x00004000
@(private = "file")
OBJ_CASE_INSENSITIVE :: 0x00000040

// Not in core:sys/windows. NtQueryInformationByName is documented as available from
// Windows 10 1703.
@(private = "file", default_calling_convention = "system")
foreign ntdll {
	NtQueryInformationByName     :: proc(ObjectAttributes: ^win.OBJECT_ATTRIBUTES, IoStatusBlock: ^win.IO_STATUS_BLOCK, FileInformation: rawptr, Length: u32, FileInformationClass: win.FILE_INFORMATION_CLASS) -> win.NTSTATUS ---
	NtQueryVolumeInformationFile :: proc(FileHandle: win.HANDLE, IoStatusBlock: ^win.IO_STATUS_BLOCK, FsInformation: rawptr, Length: u32, FsInformationClass: Fs_Information_Class) -> win.NTSTATUS ---
}

@(private = "file")
//review:ignore restates-a-fact walk cannot import gui, and core:sys/windows does not declare ERROR_DIRECTORY
ERROR_DIRECTORY :: 267
ERROR_FILENAME_EXCED_RANGE :: 206
ERROR_IO_DEVICE :: 1117

@(private = "file")
unread_windows_error :: proc(e: win.DWORD) -> scan.Unread_Reason {
 switch e {
 case win.ERROR_ACCESS_DENIED:
		return .Permission
 case win.ERROR_FILE_NOT_FOUND, win.ERROR_PATH_NOT_FOUND, ERROR_DIRECTORY:
		return .Missing
 case ERROR_FILENAME_EXCED_RANGE:
		return .Too_Long
 case ERROR_IO_DEVICE:
		return .IO
 case: return .Other
 }
}
