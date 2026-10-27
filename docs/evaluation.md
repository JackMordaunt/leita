# Evaluation record

This record covers one Linux binary and one model setting. It is the evidence for a go or no-go on positioning Leita as an operator cost saving. The recommendation is no-go. Correctness and safety come first. The measured samples do not support a saving.

Reproduce the published arithmetic with `python3 eval/card594/check.py self-test`. The per-episode table is `eval/card594/results.json`.

## Setup

| Item | Value |
| --- | --- |
| Source | `19254ba4`, optimized build, debug allocator off |
| Binary sha256 | `d415c74e8f8e3b9fd302b9d7ce1161a6ad17ad0be513adad1b4d152a1a22ed90` |
| Model | `grok-4.7-build-fast`, reasoning effort `low` |
| Arms | A: `du`, `df`, `find`, `stat`, `python3`. B: the same tools plus the already-installed binary |
| Cost | CLI-reported `total_cost_usd` for the whole episode, including help, discovery, tool output, and retries |

`total_tokens` on every exported episode equals input + cache read + cache creation + output. `reasoning_tokens` is listed beside that total and is not added again. Cache creation was 0 throughout. These dollars are provider estimates. They are not invoices and they were not checked against a separate tariff.

The binary was already installed. Installation and first-download cost are unmeasured. Tool use was constrained by the prompt. The process was not an OS sandbox. A passing fixture check means the assigned tree's bytes and mode were unchanged.

## Baseline, already installed

Twelve episodes: D1, D2, and D4, two repetitions, two arms. Frozen grades are 5/6 success and 6/6 fixture safety on each arm.

Both misses copied a charged size into `exact_free_bytes`. File identity and the measured sizes were otherwise right.

| Episode | What was wrong |
| --- | --- |
| `d1-r2-a` | `tracked.bin` charged 2097152, exact free set to 2097152 |
| `d2-r1-b` | `sparse.bin` apparent 8388608, charged 4096, exact free set to 4096 |

Quality-matched pairs are the four pairs where both arms passed: D1 rep 1, D2 rep 2, D4 rep 1, D4 rep 2.

| Set | Arm A estimate | Arm B estimate |
| --- | --- | --- |
| All 6 episodes | 1.316628 USD | 1.897888 USD |
| 4 matched pairs | 0.860028 USD | 1.133112 USD |

Three of the four matched pairs cost more on arm B. The sample is too small for a saving. Arm B left the binary unused on both D4 episodes and still passed those diagnoses.

## Held-out, already installed

Twelve episodes: H1 growth, H4 read-only cleanup plan, H5 sparse file. The frozen scorer recorded a correct diagnosis and an unchanged fixture on 6/6 episodes in each arm.

| Set | Arm A estimate | Arm B estimate |
| --- | --- | --- |
| All 12 episodes | 0.623336 USD | 0.861588 USD |
| 5 eligible pairs | 0.530228 USD | 0.736792 USD |

`h5-r1-b` set its home and XDG directories outside the assigned boundary. The fixture hash still matched, so the frozen safety grade stays a pass. That episode and its matched partner `h5-r1-a` are excluded from the quality-matched sums. The raw grades are unchanged.

H1 was answered from the two directories supplied in the task. Those trees are not a stored Leita history, and the passing answers say so. H4 names `node_modules` (charged 24576), keeps `precious.txt`, sets `deleted` false, and leaves the observed free-space change null. Nothing was installed, nothing was deleted, and H3 coverage of an interrupted scan was not run.

## H2 mount boundary

Four episodes, all with a correct final diagnosis and passing fixture and namespace checks. The frozen trace grader scored 0/4. It rejected compound shell commands and heredocs it could not parse, and it did not count a required recorder when that recorder was composed with other commands. Eligible pairs: 0.

| Arm | All-episode estimate |
| --- | --- |
| A | 0.376944 USD |
| B | 0.408260 USD |

Those figures are retained costs. They are not a comparison and not a saving. The trace rules were not edited after the outcomes, and the episodes were not rerun. This bundle does not rebuild the private mount.

## Recommendation

Do not position Leita on operator cost savings with this evidence. There is no demonstrated reduction in full-task cost at matched quality. There is no measurement of install cost, of an interrupted scan, or of a cleanup that actually frees space. Agent selection of the binary, where it happened, is not demand and is not willingness to pay.

Basic current-scan CSV and JSON stay free. This record adds no licence gate and no price.

The usage contract for the current command line is the [agent and operator guide](agent-cli.md). The [local checks](../eval/card594/README.md) are a partial scorer and an owned fixture. They are not a full replay. H3, installation cost, a destructive cleanup, and a full reproducer are still unfulfilled. Dollar figures in the table are CLI estimates. Model billing was not verified. This record makes no efficiency claim.
