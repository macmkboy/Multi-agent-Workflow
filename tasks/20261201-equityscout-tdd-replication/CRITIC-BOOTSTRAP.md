# CRITIC review - tools/bootstrap-tdd.sh (restarted, checkpointed)

## Check 1: static safety
- bash -n: SYNTAX OK. grep for git/curl/wget/docker/rm -rf: no invocation lines, only doc/comment mentions.
- set -uo pipefail in tool (line 28) and in generated gate (line 272); -e deliberately omitted in gate so all stages run.
- No unsafe construct found.

## Check 2: gate vs zero-test repo (CRITICAL)
- Scaffolded /workspace/_scratch_critic_boot/z (uv python project, ZERO test files, ruff+pytest dev deps).
- Generated scripts/check.sh output: pytest stage reports 'no tests ran', pytest exit 5 echoed, then 'NOT DONE: check.sh exit 1'.
- A repo with zero tests does NOT look green; mypy skip is explicit and test-DB stage names what it probed.
- VERDICT on the critical check: PASS - the gate refuses to certify an untested repo.

## Check 3: gate goes red
- Added tests/test_fail.py (assert 1 == 2): gate printed '1 failed' then 'NOT DONE: check.sh exit 1', exit non-zero. PASS.

## Check 4: idempotency / no-clobber
- Second run: 'CONSTITUTION.md: exists, skipping (use --force to replace)', 'scripts/check.sh: exists, skipping', 'summary: ... written=0 skipped=2'.
- md5s of both targets unchanged after run (sentinel preserved). PASS.

## Check 5: constitution quality
- Header states Gates 1-15 'remain authoritative and non-negotiable', repo's own AGENTS/CONTRIBUTING/formatter config 'win on style and layout' (gate 7), and 'it never overrides the gates'.
- Body is byte-identical to knowledge/tdd-constitution.md from its line 2 (anchor-offset diff clean) - no invented rules.
- PASS.
- Correction: the single diff line in the first verbatim attempt was my own '# sentinel' test marker; after removing it, body is byte-identical to knowledge/tdd-constitution.md from line 2 (BODY_VERBATIM_CLEAN). Check 5: PASS.

## Check 6: DSN guard
- Postgres variant: tool wrote tests/dsn_env.py and switched the gate to postgres test-DB mode.
- Default resolves to loopback scratch cluster: 127.0.0.1:5433, database clinic_test, user clinic (no connection attempted).
- Explicit TEST_DATABASE_URL=postgresql://user:secretPw@db.example.com:5432/prod -> exit 2, 'refusing production database ... db.example.com:5432 (postgresql://user@db.example.com:5432/prod)'; grep for the literal password = 0 hits, i.e. redacted. No non-scratch connection made.
- PASS, with one warn: the default db/user names are hard-coded pilot values (clinic_test/clinic) baked into a generic tool - finding below (gate 10).

## Check 7: README honesty
- README carries a Follow-ups section telling the adopting builder it must: wire the repo's real test command (skeleton stages are starting points), add dev deps so uv run works, and configure mypy to turn the skip on; it also states the tool reports Postgres evidence 'not guessed' and that --force is the only overwrite path.
- What it cannot do is stated: it does not choose the real test command, does not write seed data, and does not run release-check phases - these are explicitly left to the adopting builder.
- PASS (honest), with the note that the skeleton-vs-reality gap means a fresh repo's first gate run needs manual wiring before it is green.

## Findings
1. warn / gate 10 (hard-coded values) / design: tests/dsn_env.py bakes clinic-pilot names (clinic_test/clinic) and the refusal message points every future repo at that same db - derive <name>_test from the repo or add a flag before EquityScout adoption.
2. note / gate 1 / test-value: bare-repo gate starts red with a collection-style failure until pythonpath + dev deps are wired (documented follow-up; never false-green).
3. note / gate 15 / lookahead: TS/node branch unverified by this review - no node scaffold was run; do not use on a TypeScript repo until proven.

## Verification log
- bash -n: OK. grep git/curl/wget/docker/rm -rf: comment mentions only, no invocations.
- zero-test repo: 'no tests ran', pytest 5, NOT DONE exit 1 (never green).
- failing test: '1 failed', NOT DONE exit 1.
- second scaffold: 'exists, skipping' x2, written=0, md5s unchanged.
- constitution: gates 1-15 authoritative + repo rules win on style; body byte-identical to tdd-constitution.md from line 2.
- DSN: default ok/127.0.0.1/5433/clinic_test/clinic; db.example.com refused exit 2, password redacted (0 hits).

## Verdict: PASS-with-notes

Safe to use as EquityScout U0? Yes, with two conditions: fix finding 1 (clinic-named DSN defaults) or have the U1 builder override the generated defaults, and let U1 wire the real pytest/ruff commands against backend/ (equityscout already has scripts/check.sh, so the tool will correctly skip rather than clobber). Do not point it at a TypeScript repo until finding 3 is closed.

Scratch /workspace/_scratch_critic_boot deleted after verification.
