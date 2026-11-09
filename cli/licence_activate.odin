package leita_cli

import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:os"
import "core:strings"

import "jm:http"
import "jm:selfupdate"

import "../human"
import "../licence"
import "../version"

LICENCE_ACTIVATE_BODY_MAX :: 64 * 1024

// activate_licence is the only licence subcommand that sends anything. The
// response must verify before keep changes the line on disk, as with add.
@(private)
activate_licence :: proc(
	c: Licence_Context,
	key: string,
	w: io.Writer,
	allocator := context.temp_allocator,
) -> int {
	if key == "" || len(key) > licence.RECEIPT_MAX || strings.index_any(key, " \t\r\n") >= 0 {
		say_error(
			"that is not a shop key: give the key from your receipt, without spaces, at most %d bytes",
			licence.RECEIPT_MAX,
		)
		return EXIT_ERROR
	}

	path := licence.path_beside(c.kept, allocator)
	defer delete(path, allocator)

	if path == "" {
		say_error("no folder to keep leita's data in")
		return EXIT_ERROR
	}

	line, problem := exchange_licence_key(c, key, allocator)
	defer delete(line, allocator)
	defer delete(problem, allocator)

	if problem != "" {
		say_error("%s", problem)
		return EXIT_ERROR
	}

	l, err := licence.keep(path, line, c.key, allocator)
	defer licence.destroy(&l, allocator)

	if err != .None {
		say_error("%s", licence.describe(err))
		return EXIT_ERROR
	}
	if licence.save_receipt(path, key) != .None {
		say_error(
			"the licence was saved, but its receipt key could not be kept; activate again when storage is writable",
		)
		return EXIT_ERROR
	}

	shown := human.shown(l.licensee, allocator)
	defer if raw_data(shown) != raw_data(l.licensee) {
		delete(shown, allocator)
	}

	fmt.wprintfln(
		w,
		"added the licence: licensed to %s, %s; paid through %s",
		shown,
		TIER_TITLES[l.tier],
		l.paid_through,
	)
	return EXIT_OK
}

// exchange_licence_key uses the same bounded JSON contract as the window.
// The fixed writer refuses an oversized response while it arrives. A
// redirect is refused rather than sending a receipt key to another host.
// Nonempty results belong to allocator; the default lasts until temp reset.
@(private)
exchange_licence_key :: proc(
	c: Licence_Context,
	key: string,
	allocator := context.temp_allocator,
) -> (
	line, problem: string,
) {
	endpoint := c.activate_url
	env_buffer: [512]u8
	env_owned: string
	defer delete(env_owned, allocator)

	if endpoint == "" {
		env, err := os.lookup_env(env_buffer[:], licence.ACTIVATE_ENV)
		if err == .Buffer_Full {
			env_owned = os.get_env(licence.ACTIVATE_ENV, allocator)
			env = env_owned
		}
		endpoint = env
	}
	if endpoint == "" {
		endpoint = licence.ACTIVATE_URL
	}
	Ask :: struct {
		key: string `json:"key"`,
	}
	request, jerr := json.marshal(Ask{key}, allocator = allocator)
	if jerr != nil {
		return "", strings.clone("the activation request could not be prepared", allocator)
	}
	defer delete(request, allocator)

	body: selfupdate.Fixed(LICENCE_ACTIVATE_BODY_MAX)
	response, err := http.stream(
		"POST",
		endpoint,
		selfupdate.fixed_writer(&body),
		{
			headers = {"Content-Type: application/json", "Accept: application/json"},
			body = string(request),
			timeout = c.activate_timeout if c.activate_timeout > 0 else licence.ACTIVATE_TIMEOUT,
			no_follow = true,
			user_agent = "leita/" + version.VERSION,
		},
	)
	switch {
	case err == .No_Library:
		return "", strings.clone(
			"activation needs libcurl; install it or use leita licence add with the licence line from your receipt",
			allocator,
		)
	case err == .Timed_Out:
		return "", strings.clone(
			"the activation server did not answer in time; try again later",
			allocator,
		)
	case err == .Write_Failed || err == .Too_Large:
		return "", strings.clone(
			"the activation server returned a response larger than 64 KiB; no licence was added",
			allocator,
		)
	case err != .None:
		return "", strings.clone(
			"the activation server could not be reached; check your connection and try again",
			allocator,
		)
	}
	return licence_activation_response(
		response.status,
		selfupdate.fixed_string(&body),
		key,
		allocator,
	)
}

// licence_activation_response grants only a 200 JSON licence object. The
// caller still verifies its signature. Server diagnostics are one bounded
// line, with a reflected receipt key removed before anything is printed.
// Nonempty results belong to allocator; the default lasts until temp reset.
@(private)
licence_activation_response :: proc(
	status: int,
	body, key: string,
	allocator := context.temp_allocator,
) -> (
	line, problem: string,
) {
	if status == 200 {
		Granted :: struct {
			licence: string `json:"licence"`,
		}
		granted: Granted
		err := json.unmarshal_string(body, &granted, .JSON, allocator = allocator)
		if err != nil || granted.licence == "" {
			delete(granted.licence, allocator)
			return "", strings.clone(
				"the activation server returned no licence; try again later",
				allocator,
			)
		}
		return granted.licence, ""
	}
	if status >= 400 && status < 500 {
		Fault :: struct {
			message: string `json:"message"`,
		}
		fault: Fault
		err := json.unmarshal_string(body, &fault, .JSON, allocator = allocator)
		defer delete(fault.message, allocator)

		if err == nil && fault.message != "" {
			redacted, owned := strings.replace_all(fault.message, key, "[redacted]", allocator)
			defer if owned {
				delete(redacted, allocator)
			}

			message := redacted
			if end := strings.index_any(message, "\r\n"); end >= 0 {
				message = message[:end]
			}
			if message != "" {
				return "", fmt.aprintf(
					"activation refused (HTTP %d): %s",
					status,
					message[:min(len(message), 200)],
					allocator = allocator,
				)
			}
		}
		switch status {
		case 404:
			return "", strings.clone(
				"activation refused (HTTP 404): no licence was found for this key; check the receipt or refund status",
				allocator,
			)
		case 409:
			return "", strings.clone(
				"activation refused (HTTP 409): the order has not settled yet; try again later",
				allocator,
			)
		case 423:
			return "", strings.clone(
				"activation refused (HTTP 423): this order is waiting for a licence decision",
				allocator,
			)
		}
		return "", fmt.aprintf(
			"activation refused (HTTP %d): the server did not accept the key",
			status,
			allocator = allocator,
		)
	}
	if status >= 300 && status < 400 {
		return "", fmt.aprintf(
			"activation refused a redirect (HTTP %d); check the activation address",
			status,
			allocator = allocator,
		)
	}
	return "", fmt.aprintf(
		"the activation server could not complete the request (HTTP %d); try again later",
		status,
		allocator = allocator,
	)
}
