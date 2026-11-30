# Leita

## Trial

The Pro evaluation is None until an explicit Pro action starts it. None is not expired. Licence status, help, an ordinary or repeated scan, saving a baseline, a CSV or JSON of the current scan, and `leita monitor list`, `off` and `remove` do not write `first-use` or `trial-seen`.

These start a missing evaluation once, after the input is valid: `--compare` when an earlier snapshot of that place was read; a PDF or HTML report; `monitor add`, `on`, `run`, `import` and `webhook add`. `--compare` with no readable earlier snapshot does not. A run while monitoring is off, or while settings cannot record it, does not. An evaluation already open or over is not restarted. A build already covered by `pro_for_this_build` does not stamp paid use. Checks inside a monitoring run do not write the evaluation.

A saved earlier snapshot that cannot be read is not reported as no earlier scan. The current Free scan and its CSV or JSON stay available.

## Watch transfer

`leita monitor export` writes place, schedule and limits only (`leita.watches/1`), mode 0600, and refuses a symlink destination. It omits metrics paths, URLs, secrets, keys, history, baselines and the evaluation. Import checks the whole file before it changes anything. It adds new places, leaves an identical schedule and limits untouched, and rejects the file on a duplicate or a different schedule or limits. It does not start monitoring, make a network request, or import webhooks, credentials, history or a licence. A rejected, conflicting or monitoring-on import does not start an evaluation. Monitoring can be turned on after the preview and before the apply: the write is then refused, and the evaluation may already have started.
