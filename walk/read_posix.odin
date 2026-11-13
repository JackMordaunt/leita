#+build darwin, freebsd
package walk

import "core:sys/posix"

import "../scan"

@(private)
unread_errno :: proc(e: posix.Errno) -> scan.Unread_Reason {
	#partial switch e {
	case .EACCES, .EPERM:
		return .Permission
	case .ENOENT, .ENOTDIR:
		return .Missing
	case .ENAMETOOLONG:
		return .Too_Long
	case .EIO:
		return .IO
	case:
		return .Other
	}
}
