package leita_cli

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

import "../monitor"
import "../settings"

@(test)
monitor_webhook_list_hides_credentials_path_query_and_secret :: proc(t: ^testing.T) {
	b: Monitor_Bench
	monitor_bench_open(t, &b)
	defer os.remove_all(b.dir)

	stamp := monitor_join(filepath.dir(b.c.paths.history), "first-use")

	// A URL that is not acceptable must not start an evaluation.
	b.c.unlocked = false
	code, refused := monitor_run_monitor(&b, "webhook", "add", "http://example.com/leita")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(refused, "not https"), refused)
	testing.expect(t, !os.exists(stamp), refused)
	code, refused = monitor_run_monitor(&b, "webhook", "add", "https://")
	testing.expect_value(t, code, monitor.EXIT_FAILED)
	testing.expect(t, strings.contains(refused, "names no server"), refused)
	testing.expect(t, !os.exists(stamp), refused)
	st: settings.Store
	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	_, trial_set := settings.get(&st, settings.TRIAL, context.temp_allocator)
	testing.expect(t, !trial_set, "a refused URL must not store an evaluation")
	settings.close(&st)
	b.c.unlocked = true

	url := "https://user:s3cret@hooks.example:8443/tok_pathsecret?q=querys3cret#frag"
	added: string
	code, added = monitor_run_monitor(&b, "webhook", "add", url)
	testing.expect_value(t, code, 0)
	testing.expect(t, strings.contains(added, "its secret, for checking X-Leita-Signature"), added)
	secret := ""
	for line in strings.split_lines(added, context.temp_allocator) {
		mark := "request: "
		if i := strings.index(line, mark); i >= 0 {
			secret = strings.trim_space(line[i + len(mark):])
		}
	}
	testing.expect(t, secret != "" && len(secret) >= 32, secret)

	_, listed := monitor_run_monitor(&b, "webhook", "list")
	testing.expect(t, strings.contains(listed, "https://hooks.example:8443\n"), listed)
	for hidden in ([]string{"user:s3cret", "s3cret", "tok_pathsecret", "querys3cret", "frag", secret, "  secret "}) {
		testing.expectf(
			t,
			!strings.contains(listed, hidden),
			"list showed %q in %s",
			hidden,
			listed,
		)
	}

	_, revealed := monitor_run_monitor(&b, "webhook", "list", "--show-secret")
	testing.expect(t, strings.contains(revealed, url), revealed)
	testing.expect(t, strings.contains(revealed, secret), revealed)

	testing.expect(t, settings.open(&st, b.c.paths.settings) == nil)
	_, err := settings.hook_add(
		&st,
		"https://user:s3cret@/tok_pathsecret?q=querys3cret",
		"hmac-SECRET-value",
		false,
		2,
	)
	testing.expect(t, err == nil)
	_, err = settings.hook_add(
		&st,
		"tok_pathsecret querys3cret s3cret",
		"hmac-OTHER-value",
		false,
		3,
	)
	testing.expect(t, err == nil)
	settings.close(&st)

	_, listed = monitor_run_monitor(&b, "webhook", "list")
	testing.expect(t, strings.contains(listed, "unreadable destination"), listed)
	for hidden in ([]string{"tok_pathsecret", "querys3cret", "s3cret", "hmac-SECRET-value", "hmac-OTHER-value", "user:"}) {
		testing.expectf(
			t,
			!strings.contains(listed, hidden),
			"list showed %q in %s",
			hidden,
			listed,
		)
	}
	_, revealed = monitor_run_monitor(&b, "webhook", "list", "--show-secret")
	testing.expect(t, strings.contains(revealed, "hmac-SECRET-value"), revealed)
	testing.expect(t, strings.contains(revealed, "tok_pathsecret querys3cret s3cret"), revealed)
}
