# Leita for agents and operators

Leita's core scan is a local command. It does not need a window, a network connection, an account, or an agent framework. A CSV or JSON report of the current scan is free for every user. HTML and PDF, and a comparison against an earlier scan, need a licence after the 30-day evaluation.

`leita -h` is the flag list. This page is the contract those flags do not spell out. Schema detail is in `report/SCHEMA.md` (`leita.report/1`).

## Commands that work

```sh
leita /path/to/directory
leita /path/to/directory --report - --format json --no-history
leita /path/to/directory --report - --format csv --top 20 --reclaim
leita history --json
```

`scan` is not a subcommand. Name the directory you want to read: `leita /path/to/directory`. `leita scan /path` fails because `scan` and `/path` are two positional arguments. `leita scan` with no further argument scans a path named `scan` when that path exists.

`--json` is an unknown flag on a scan. The scan report is `--report - --format json`. `leita history --json` is a valid history command and writes a JSON array.

With no target, Leita scans the home directory. Pass the directory you mean, and pass `--no-history` when the run must not write a scan record.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | The scan finished and no requested limit was crossed. |
| 1 | A bad flag, or a target that could not be scanned. |
| 2 | `--warn-used` was reached. |
| 3 | `--fail-used` or `--min-free` was reached. |

`leita update --check` uses exit 2 for a different event: a newer release exists. Read that code only on the `update` command.

`--warn-used`, `--fail-used`, and `--min-free` describe the whole volume that holds the target. They do not describe the target directory's own bytes. `used_percent` is `100 * (total − free) / total` for that volume.

## Sizes

Known byte quantities in JSON are integers. A nullable exact field such as `frees` is that integer when the exact reclaim is known, and null when it is unknown. Null is not an integer, and it is not 0.

`bytes` is a charged share of allocated space. It is not the number of bytes a deletion will free.

`frees` is the exact reclaim of that one file when Leita knows it, including 0. When the exact figure is unknown, `frees` is null. Null is not 0, and it is not a stand-in you should replace with `bytes`. Copying `charged_bytes` into an exact-free answer is a wrong answer on the measured tasks.

A directory row's `bytes` is a rollup. Its `frees` stays null.

`totals.unread` counts directories the scan could not open or list. A nonzero unread count means coverage is incomplete. Totals exclude unread contents, whose size is unknown, and the unseen names are absent from the lists.

Apparent length is not a report field. A sparse file can have a large length and a small charged size. Measure apparent size with the platform's file status when the task asks for it.

On the measured unprivileged btrfs fixture, `accounting.logical` was true, ordinary listed files had `frees` null, and one extra hard-link name had `frees` 0 because deleting that name freed nothing while another link remained. `filesystem` was `other`. Those are observations of that fixture. They do not redefine the flags on other platforms, and the report still has no apparent-length field.

The human summary prints about 20 rows in decimal units (`2.1 MB`). That rounding is not the JSON integer. `--top N` applies only to a report, and it is an error unless `--report` is set. The report default is 50. `--top` bounds the printed lists. It does not hide `totals.unread`.

## Inspection and cleanup

A scan and a `--reclaim` report are inspection. `--reclaim` adds groups that can be rebuilt, with charged sizes and the same `frees` rule. The command line has no delete verb. `leita history` lists changes Leita already made when some other action requested them. It is not a cleanup command.

A cleanup plan names candidates, keeps `deleted` false until something is actually unlinked, and leaves `observed_free_change_bytes` null until a free-space change is measured. Planning does not remove `precious` files. Do not treat a candidate's charged size as bytes already freed.

Preserve the state directories assigned to the run. The Linux evaluation fixtures used an owned HOME and XDG directory set; other platforms use their own application-data defaults. Do not retarget an assigned directory to a shared temporary location.

## Coverage limits

A directory scan still reports volume free space for the filesystem that holds the target. Files on another mount are not part of the target's charged total. The evaluated mount-boundary task did not produce an eligible comparison. See the [evaluation record](evaluation.md).

An interrupted scan is not a finished report. The evaluated runs did not include a killed-scan trial.

Non-UTF-8 names are written with U+FFFD in `path`. The schema field `path_base64` sits beside that path and carries the original bytes in standard base64. A newline inside a name is a JSON escape, still one path.

The [evaluation record](evaluation.md) states what the measured trials support. [Local checks](../eval/card594/README.md) score a diagnosis and build an owned fixture. They do not replay the model runs.
