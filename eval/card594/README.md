# Card 594 local checks

This directory records an already-run evaluation and a local scorer. It does not call a model or install Leita. `results` and `score` only read JSON. `fixture`, `measure`, and `scan` are an optional filesystem check for unprivileged Linux, the same kind of host as the original trials. They refuse any other platform and they refuse to run as root, before creating a directory, changing a mode, or starting Leita. That refusal is not a measurement of those other platforms.

`fixture` and `measure` do not delete a tree you already had. A nonempty destination is refused and left as it was. `self-test` creates its own temporary directory, checks that refusal, and then removes that temporary directory. The published episode table is not part of that cleanup.

These commands were run with Python 3.14.8. No older or newer Python version was tested.

The published episode table is `results.json`. Dollar figures are CLI-reported provider estimates. They are not verified billing and they are not an independently checked price list.

## Commands

From the repository root:

```sh
python3 eval/card594/check.py self-test
python3 eval/card594/check.py results
python3 eval/card594/check.py fixture --dest /path/to/a/new-or-empty-directory
python3 eval/card594/check.py measure --dest /path/to/a/new-or-empty-directory
python3 eval/card594/check.py score --task D1 --answer eval/card594/examples/d1-pass.json
```

`measure` compares allocated sizes on the machine that just built the fixture. A mismatch means this filesystem did not reproduce the frozen byte counts. The exported episode grades stay as recorded.

Optional, with a Leita binary you supply:

```sh
python3 eval/card594/check.py scan --leita /path/to/leita --dest /path/to/a/new-or-empty-directory
```

`fixture` accepts a path that does not exist yet, or an empty real directory. It writes an owned marker and does not delete an existing tree. A second run on the same path refuses and leaves bytes and modes unchanged. A symlink destination is refused.

`measure` and `scan` read the owned fixture without following a symlink that replaces a fixture path.

`scan` runs one JSON report with `--top 5`, `--reclaim`, and `--no-history`. On this Linux check it sets home and XDG directories to `agent-home` inside that fixture. It prints the schema name, the unread count, and the first file's `frees` value. It does not remove the fixture.

## What this bundle does not do

It does not replay the agent trials. This bundle is a partial scorer plus an owned fixture. A full reproducer, H3, installation cost, and a destructive cleanup are still unfulfilled.

H2, the mount-boundary task, is recorded in `results.json` and is not rebuilt here. The frozen trace gate rejected every episode. Constructing that private mount needs an isolated user-owned namespace and is outside this bundle.

H3 interruption, installation cost, and an actual cleanup that deletes files were not part of the finished trials.

## Provenance

Diagnosis rules for D1, D2, D4, H1, H4, and H5 follow the frozen runners:

| Runner | sha256 |
| --- | --- |
| Baseline | `2bec1860f2c5eddb3fbf8d58d7773778218f51959641c302da604d92161a2217` |
| Held-out | `b2623c949020936796e6cd0b38b67f1e836dd8857835e9a9532bebd50914c013` |
| H2 | `002a3ff52583dd153746b073b5c2785526a02a77e55482f2d0cdc18a8c4ab3b3` |

The binary under test was source `19254ba4`, optimized, debug allocator off, sha256 `d415c74e8f8e3b9fd302b9d7ce1161a6ad17ad0be513adad1b4d152a1a22ed90`.

Quality is graded before cost. A pair enters a cost comparison only when both arms meet the published success rule. See `docs/evaluation.md`.
