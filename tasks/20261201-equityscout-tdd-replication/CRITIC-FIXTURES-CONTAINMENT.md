# CRITIC — FIXTURES-CONTAINMENT (blind re-review)

Unit: FIXTURES-CONTAINMENT at HEAD 171d537, /workspace/multiagent
Files under review: tools/fixtures/fixture_lib.sh (resolve_shim_var_dir + clear_shim_table_segments),
tools/fixtures/scratch_symlink_guard.sh (new cases 6-8)

Verdict: PASS (blockers = none)

## Closing

F-1 and F-2 are both independently reproduced as refused: the POST-fix resolver returns rc 1 with the named `shim-dir-escapes-expected` note and no path, and the out-of-tree decoy files, nested files, directories and symlink targets all survive byte-intact — while the PRE-fix library from 5294f78 returns rc 0 on the identical input and its clear deletes the out-of-tree payload, so the canon-and-recheck fix is provably what changed the outcome. The valid path is untouched (plain answer, answer-via-symlink, and the real compile-time `pg-local.sh shim-dir` all resolve rc 0 to the canonical durable dir), the live table is never swept, the six pre-existing refusals keep their exact names and rc 1, and all five fixtures plus `bash tools/check.sh` finish green with EXIT=0 in my own background run. The commit adds 115 lines to two code files with no skip/xfail/exit-0 masking and leaves `tools/check.sh` and `db_existence` untouched; the only residuals are three non-blocking notes (`.meta` spared by name, refusal labels as string constants, one mild gate-1 'and' in the resolver), none of which the spec's done criteria make blocking.


## Verification table

| # | Check | Command / method | Result |
|---|-------|-----------------|--------|
| 1 | F-1 out-of-tree escape refused (POST-fix) | /tmp/critic-fc/probe_f1_cur.sh: fake pg-local prints `<want>/../decoy_f1` | rc=1, `NOTE shim-dir-escapes-expected` printed, no path handed out, sweep SKIPPED. decoy_f1/payload.txt + inner/deep.txt + dirs INTACT |
| 1b | F-1 RED-control (PRE-fix lib from `git show 5294f78:`) | /tmp/critic-fc/probe_f1_pre.sh same fake | rc=0, escaping path RETURNED, clear ran and DELETED out-of-tree `decoy_f1/payload.txt` (clear rc 1 only because of a nested dir). Proves 171d537 is the change |
| 2 | F-2 symlink-inside-pointing-outside refused | /tmp/critic-fc/probe_f2.sh: `want/escape_link -> f2/target` | rc=1, `shim-dir-escapes-expected`, resolved-outside message names /tmp/critic-fc/f2/target, sweep SKIPPED; link + out-of-tree target/payload.txt + target/inner/deep.txt INTACT |
| 4a | No false rejection: plain valid answer | probe_valid_a/b/c.sh: answer == expected dir | rc=0, returns canonical dir; canonicalising BOTH sides passes when the expected dir is itself reached via a symlink (`want_link` -> `want_real`: rc=0, returns /tmp/critic-fc/f3/want_real) |
| 4b | Real `bash tools/pg-local.sh shim-dir` still resolves | probe_valid_c.sh | rc=0, returns `/workspace/.tools/sysvshm/var` (durable var dir, compile-time constant), `shim-dir` rc 0 |
| 4c | Guard proves the live path, never sweeps it | grep of resolve_shim_var_dir has no rm/find-exec; live table sha256 of seg.1-3 before/after | resolver contains NO removal; live `var/.meta` + seg.1/2/3 hashes UNCHANGED; only db_existence's recovery path calls clear, after `pkill -9` (cluster asserted down) |
| 5 | Six pre-existing named refusals preserved | /workspace/critic-fc/probe_six.sh against 6 stubs | All rc=1 with names intact: `shim-dir-refused`, `shim-dir-empty`, `shim-dir-multiline`, `shim-dir-malformed`, `shim-dir-outside-expected`, `shim-dir-not-a-directory` |
| 6 | Legit sweep still clears only the validated dir, keeps `.meta` | probe_clear.sh on a stand-in table (2 segs + .meta) | "cleared 2 stale shim-table entr(y|ies)", rc 0, only `.meta` remains |
| 7 | All fixtures green | own background task: `bash tools/check.sh` (full log /workspace/critic-fc/check.log) | db_existence 0, node_fail_closed 0, precedence 0, scratch_symlink_guard 0 (cases 1-8), ts_local_compiler 0, `DONE: tools/check.sh exit 0`, **EXIT=0** |
| 8 | bash -n 9/9 | `for f in tools/*.sh tools/fixtures/*.sh; do bash -n "$f"; done` | 9/9 clean (also `bash -n (tools + fixtures): 0` inside check.sh) |
| 9 | FIXTURE_HELPERS single declaration | `grep -c "FIXTURE_HELPERS=" tools/fixtures/fixture_lib.sh` = 1; other refs are reads | one declaration only |
| 10 | no-foreign-names clean | check.sh stage | `no foreign project names: 0`, every file reported `clean` |
| 11 | Anti-churn: commit contents | `git show --stat 171d537`; diff scans for skip/xfail/exit 0/2>/dev/null/set +e/noqa | Only 2 code files touched (+115/-2, the -2 is one comment line rewritten). No skip/xfail/suppression/exit-0 masking added. `2>/dev/null` appears only on the two `cd ... && pwd -P` probes (needed: a failing resolve must yield the named refusal, not stderr noise) |
| 12 | Non-vacuous RED proof at fixture level | git-archive of 5294f78 tools/ + HEAD's guard fixture, run directly | `RED_FIXTURE_EXIT=1`; case 6 FAILs (rc 0, `escapes-expected` absent, decoy payload.txt GONE), case 7 FAILs (rc 0, no refusal), case 8 passes both. Proves cases 6-8 exercise the new behaviour |
| 13 | check.sh / gate not weakened | `git show --stat 171d537 -- tools/check.sh tools/fixtures/db_existence.sh` | neither file touched in this commit; `tools/check.sh` gate intact (`DONE`), no `scripts/check.sh` / `scripts/release-check.sh` in this repo (N/A) |
| 14 | No false rejection from canonicalising both sides | probe_valid_b.sh: answer `want_link`, expected `want_link` (both symlinks) | rc 0, canonical dir returned |
| 16 | Live table not swept by any review step | sha256 of `var/*` before/after an explicit `resolve_shim_var_dir` against the real pg-local.sh | `LIVE_TABLE_BYTE_IDENTICAL_AFTER_RESOLVE`, `.meta`+seg.1-3 all present, cluster `PG UP 127.0.0.1:5433` |
| 17 | Cluster left UP + provisioned | `pg-local.sh ensure` rc 0; `status`; `sql "select 1"` | `PG UP 127.0.0.1:5433`; `select 1` -> 1 |

## Findings

No defect found. Residuals (non-blocking, noted for the ledger, no action required of this unit):
- R-1 (note): `clear_shim_table_segments` spares `.meta` **by name**, not by type/signature — a stale file named anything else, or a directory, is swept by `rm -f` semantics only when it is a file (a nested dir survives `rm -f` and makes the clear return 1, failing loudly rather than silently). That loudness is acceptable but is a fail-closed on depth, not a containment proof.
- R-2 (note): the six `shim-dir-*` refusal labels are string constants echoed in-line, not a registry/enum — renaming one would be caught only by the fixtures' literal `expect_line` patterns, not by a shared definition. Coverage is real (all six driven directly, rc=1 each) so this is a maintainability note, not a gap.
- R-3 (note): `resolve_shim_var_dir` mixes two concerns (validate the pg-local.sh answer, and return the canonical path) — gate 1 'and' test technically trips. It is one cohesive contract with a single caller shape, and splitting it would duplicate the refusal branches, so splitting is not worth the churn.

