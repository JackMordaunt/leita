# Handing leita to another operator

This is the local watch list and the licence line on one machine. It is not a
fleet console, a backup, or a record that coursework, project files or case
records were kept. Leita does not promise retention or any compliance control.
A watch is a directory this machine may scan on a schedule. It is not an
allowlist: `leita /some/other/path` still reads that path.

Install the way this machine already installs leita. The packages and the
Linux journal service are in the [README](../README.md) install section and
under `packaging/linux/`. A volume check from an existing RMM tool is
[tools/rmm/USAGE.txt](../tools/rmm/USAGE.txt). Nothing here adds an account or
a service.

## Places

On the machine that already watches them:

```sh
leita monitor list
leita monitor export watches.json
```

Open `watches.json` and read every path before you hand the file on. The paths
are the sensitive part. The file is schema `leita.watches/1`: each place, how
often it is scanned (`hourly`, `daily` or `weekly`), and the limits (`warn_used`,
`fail_used`, `min_free` in bytes, `full_within` in days, `growth`). Zero means
that limit is off.

The file does not contain the metrics destination, webhook URLs, signing
secrets, the licence, the receipt key, the trial clock, scan history,
baselines, run rows or queued deliveries. Where the system distinguishes them,
the file is written so only the account that wrote it can read it.

Do not copy `settings.db`, `history.db` or `baselines/`. Those hold history,
filenames and, in `settings.db`, webhook secrets.

On the next machine the directories must already exist, and the paths in the
file must be absolute. Monitoring has to be off, otherwise a running schedule
would pick up a new root on its next run. `leita monitor list` says whether it
is on. `leita monitor off` turns it off and leaves the places in place.

```sh
leita monitor import watches.json
leita monitor list
```

Import adds a place that is not watched yet. A place already watched with the
same schedule and limits is left as it is, including when it was added. One
place whose schedule or limits differ, a repeated place, or any field the
schema does not list, refuses the whole file and changes nothing. Import does
not turn monitoring on and does not contact the network. It does not copy a
licence, a receipt key, scan history, or an evaluation stamp. A stamp already
stored is left as it is. On a machine with no evaluation yet, a file that has
been accepted is the same kind of Pro action as `leita monitor add`: that is
when an evaluation can start. A malformed file, a conflicting place, or an
import while monitoring is on changes nothing and does not start one.

`leita monitor on` is a separate step, for when this operator wants the
schedule to run. Delete `watches.json` once it has been imported.

## Licence

The signed line names the holder and what the line unlocks. It is not a public
file. Give it only to an operator the organisation's licence covers.

```sh
leita licence add FILE
```

`FILE` is the receipt download or the line beginning `leita.`. Add checks it
on that machine and does not keep the shop key. Do not copy `licence-key`,
`first-use` or `trial-seen`. Copying the trial files would move this machine's
evaluation clock onto the next one.

`leita licence activate KEY` is the existing exchange for a shop key, and it
stores that key so a later refresh can run. Use it only on a machine that
should keep the shop key. The licence commands are already in the README.
This page does not add another way to fetch a licence.

An Organisation line is the same Pro features, for internal use at that
organisation's locations. It is not a seat server and it does not bind the
line to one computer.

## Review, and what was decided

A scan you do not want kept:

```sh
leita /path/to/place --report - --format json --no-history
```

A CSV or JSON of the current scan is free. HTML, PDF and a comparison need
Pro after the 30-day evaluation. `--reclaim` lists things that can be built
again. It does not delete them. The command line has no delete command.

```sh
leita history --json
```

That is what leita already moved or deleted. A choice to leave a file where
it is, including coursework, a project tree or a sensitive record, is not
recorded. A missing history row is not an approval. Write the decision down
yourself, outside leita: the path or the item, why it stays, who decided, and
the date. Leave that note where the next operator will find it, in your own
notes or in the ticket you hand on. Leita does not keep an approval record.

## Webhooks

Webhooks are not in the export. Add one again on the next machine if it is
still wanted. `leita monitor webhook add` checks the URL first. A URL that is
refused does not start an evaluation. When the URL is accepted, add prints the
new signing secret once, for the server that checks `X-Leita-Signature`.

`leita monitor webhook list` shows the scheme and host, and whether delivery
worked. It does not show the user, the path, the query or the secret.
`leita monitor webhook list --show-secret` prints the full destination and the
signing secret. That output is sensitive. Do not paste it into the handover
file or a ticket.
