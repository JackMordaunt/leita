#+build darwin
package leita_view

import "base:runtime"

import CF "core:sys/darwin/CoreFoundation"
import "core:time"

@(private)
UTF8 :: CF.StringEncoding(CF.StringBuiltInEncodings.UTF8)

@(private)
style_key: CF.StringRef

@(private)
dark_value: CF.StringRef

@(private, thread_local)
synced_at: i64

@(private, init)
theme_init :: proc "contextless" () {
	context = runtime.default_context()
	style_key = CF.StringCreateWithCString(nil, "AppleInterfaceStyle", UTF8)
	dark_value = CF.StringCreateWithCString(nil, "Dark", UTF8)
}

// system_dark reports whether macOS is drawing dark. AppleInterfaceStyle is
// "Dark" then, and absent for light. The global domain is re-read at most
// once a second, so a change shows up on a later frame.
system_dark :: proc() -> bool {
	if style_key == nil || dark_value == nil {
		return false
	}
	now := time.tick_now()._nsec
	if synced_at == 0 || now - synced_at >= i64(time.Second) {
		CF.PreferencesAppSynchronize(CF.kPreferencesAnyApplication)
		synced_at = now
	}
	style := CF.PreferencesCopyValue(
		style_key,
		CF.kPreferencesAnyApplication,
		CF.kPreferencesCurrentUser,
		CF.kPreferencesAnyHost,
	)
	if style == nil || CF.GetTypeID(style) != CF.StringGetTypeID() {
		if style != nil {
			CF.Release(style)
		}
		return false
	}
	defer CF.Release(style)
	return CF.StringCompare(CF.StringRef(style), dark_value, {}) == .EqualTo
}
