#+build darwin
package scan

import "core:strings"
import CF "core:sys/darwin/CoreFoundation"
import IO "core:sys/darwin/IOKit"

/*
What stores `device`, as the I/O Registry describes the hardware behind it.

A volume is rarely the device that reports its medium: an APFS volume sits in a
container, the container on a partition, the partition on the drive. The search climbs
from the volume through its parents to the first entry carrying the drive's
characteristics, so every volume on one drive gets the drive's answer. A device the
registry does not know, such as a network share's, and a drive that does not say,
such as a card reader, are Unknown.
*/
@(private)
media_of :: proc(device: string) -> Media {
	name := strings.trim_prefix(device, "/dev/")
	if name == "" {
		return .Unknown
	}
	matching := IO.BSDNameMatching(
		MAIN_PORT_DEFAULT,
		0,
		strings.clone_to_cstring(name, context.temp_allocator),
	)
	if matching == nil {
		return .Unknown
	}
	// Releases the matching dictionary, found or not: CF_RELEASES_ARGUMENT in IOKitLib.h.
	service := IO.ServiceGetMatchingService(MAIN_PORT_DEFAULT, matching)
	if service == 0 {
		return .Unknown
	}
	defer IO.ObjectRelease(service)

	characteristics := IO.RegistryEntrySearchCFProperty(
		service,
		transmute(^IO.name_t)cstring("IOService"),
		CF.STR("Device Characteristics"),
		nil,
		REGISTRY_ITERATE_RECURSIVELY | REGISTRY_ITERATE_PARENTS,
	)
	if characteristics == nil {
		return .Unknown
	}
	defer CF.Release(characteristics)
	if CF.GetTypeID(characteristics) != CF.DictionaryGetTypeID() {
		return .Unknown
	}
	medium := CF.DictionaryGetValue(CF.DictionaryRef(characteristics), rawptr(CF.STR("Medium Type")))
	if medium == nil || CF.GetTypeID(medium) != CF.StringGetTypeID() {
		return .Unknown
	}
	buf: [32]u8
	utf8 := CF.StringEncoding(CF.StringBuiltInEncodings.UTF8)
	if !CF.StringGetCString(CF.StringRef(medium), cstring(raw_data(buf[:])), len(buf), utf8) {
		return .Unknown
	}
	switch string(cstring(raw_data(buf[:]))) {
	case "Solid State":
		return .Solid
	case "Rotational":
		return .Rotational
	}
	return .Unknown
}

@(private = "file")
MAIN_PORT_DEFAULT :: 0
@(private = "file")
REGISTRY_ITERATE_RECURSIVELY :: 0x1
@(private = "file")
REGISTRY_ITERATE_PARENTS :: 0x2
