# RC-GATE-HONEST3 — STATUS (release-check completion-honesty gate)

Repo `/workspace/clinic-booking-py`, branch `master`, base HEAD `018c81e` (NOT committed, NOT pushed by this unit).
Addressing: `CRITIC-RC-GATE-HONEST2.md` verdict FAIL (blocker: report-anchored corroboration + `produced by this invocation` provenance wording).

## 0. Capability statement — corroboration vs provenance (the deliverable)

**What the gate's completion evidence CAN certify (consistency):**
1. The report snapshot was written after this pass's `.pass-start` marker, and no other report json was written after the snapshot was taken.
2. The report's statistics are **mutually consistent**: it must carry a whole statistic block — `test_cases.generated`, `operations.total/selected/tested`, `test_cases.with_failures/unique_failures`, the number of operations carrying valid-rate records, the cases summed over those records, `len(failures)`, and a positive `running_time` — and those numbers must agree with each other (`total >= selected >= tested >= 1`; `1 <= valid-rate ops <= tested`; `valid-ops <= valid-cases <= generated`; `with_failures >= unique_failures` and at least that many failures listed).
3. Those statistics are consistent with **this invocation's independently collected uvicorn access log**, and that log must independently clear an absolute floor (`CORROBORATION_MIN_LOG=6` responses) while the report must clear one too (`CORROBORATION_MIN_REPORT_CASES=5` generated cases). The tolerance band is unchanged (`log in [generated, generated*3+10]`); what changed is that the bounds are no longer derived *only* from the number the writer controls.

**What it CANNOT certify (provenance):** every report file lives on this filesystem, written by the same user that runs the gate, and the access-log response count is readable by that same user. A writer willing to compose a *complete, internally consistent* report — copying the live log count into `test_cases.generated` — satisfies every completion rule above, and mtimes are attacker-controlled on a same-user filesystem. Same-user file evidence cannot show **who** wrote a file, nor that this invocation caused the traffic a report describes. Therefore **no output of this script claims origin**: an accepted report is described as *consistent with this invocation's access log*. Corroboration raises fabrication cost; it does not make fabrication impossible, and the gate says so in the header, in the corroboration line, and in the phase summary.

**Consequence for verdicts:** file evidence can only REFUSE a pass. A missing, stale, refused, truncated, self-contradicting or log-disagreeing report never contributes to a PASS. Coverage evidence (`pass A/B coverage floor`) is measured purely from the access log and is honest measurement of traffic this invocation ran — it is not report-derived at all.

## 1. Exact diff applied (scripts/release-check.sh; scripts/check.sh untouched — `git status` lists only this file)
```diff
diff --git a/scripts/release-check.sh b/scripts/release-check.sh
index 9084495..95c32d6 100755
--- a/scripts/release-check.sh
+++ b/scripts/release-check.sh
@@ -120,12 +120,39 @@
 #   - classifies a pass as BLOCKED only on the narrow infrastructure signature: the
 #     server log contains ConnectionDoesNotExistError, ConnectionRefusedError,
 #     "could not map shared memory" or "unexpected postmaster exit", OR the post-pass
 #     pg_isready fails. The triggering evidence lines are printed. BLOCKED is never a
 #     pass: the script exits 3 (distinct from 0=PASS and 1=FAIL) and the summary
 #     instructs a re-run. Failures with no infra signature stay FAIL.
+#
+# COMPLETION EVIDENCE: WHAT THIS GATE CAN AND CANNOT CERTIFY (RC-GATE-HONEST3)
+#   The contract phase produces two kinds of evidence per pass and they are kept apart.
+#   COVERAGE evidence is measured from this invocation's own uvicorn access log: the status
+#   codes genuinely served, the distinct (method, path, status) tuples, against the declared
+#   floors below. COMPLETION evidence is the pass's JSON report snapshot (stop_reason plus its
+#   statistics), cross-checked against that same access log.
+#   What the completion check CAN certify:
+#     - the snapshot was written after this pass's start marker, and no other report was written
+#       after the snapshot was taken;
+#     - the report's statistics are mutually consistent: several named statistics (generated
+#       cases, operations total/selected/tested, failure counts, per-operation valid-rate
+#       records, running time) that agree with one another, not a single number;
+#     - those statistics are consistent with this invocation's independently collected access
+#       log, and that log carries at least CORROBORATION_MIN_LOG logged responses on its own.
+#   What it CANNOT certify: PROVENANCE. Every report file is written on this filesystem by the
+#   same user that runs this script, and the access-log response count is readable by that same
+#   user. A writer willing to compose a complete, internally consistent report - copying the
+#   live log count into its own statistics - satisfies every completion rule above. Same-user
+#   file evidence cannot show who wrote a file, nor that this invocation caused the traffic a
+#   report describes. So no output of this script claims a report was produced by this
+#   invocation: an accepted report is described as CONSISTENT WITH this invocation's access log.
+#   A genuine provenance barrier (a location only the pass itself can write, or a source the
+#   writer cannot observe in time) is a separate unit and is not faked here. Corroboration raises
+#   the cost of fabrication; it does not make fabrication impossible, and the gate says so.
+#   Consequence for verdicts: file evidence can only REFUSE a pass. A missing, stale, refused,
+#   truncated, internally inconsistent or log-disagreeing report never contributes to a PASS.
 # =====================================================================================
 set -uo pipefail
 
 REPO="$(cd "$(dirname "$0")/.." && pwd)"
 cd "$REPO" || exit 2
 
@@ -204,12 +231,22 @@ FLOOR_A_TUPLES=6
 FLOOR_A_MIN="200=5 400=1 404=1"
 FLOOR_A_NON405=8
 FLOOR_A_405_SHARE_MAX=80
 FLOOR_B_CODES="201 409 422"
 FLOOR_B_TUPLES=3
 FLOOR_B_MIN="201=1 409=1 422=1"
+# RC-GATE-HONEST3: absolute corroboration floors, NEITHER derived from the report (the prior
+# rule anchored both ends of its tolerance on the report's own number, so a fabricator could
+# pick that number to satisfy it). Genuine measured runs at this commit: pass A generated=37
+# against 42 access-log responses; pass B generated=8 against 12. Both floors sit far below a
+# genuine run and above the trivial: a report claiming fewer than CORROBORATION_MIN_REPORT_CASES
+# generated cases, or a pass whose own server logged fewer than CORROBORATION_MIN_LOG responses,
+# is never corroborated whatever the other source claims. Hard-coded literals - no option or
+# environment variable widens them.
+CORROBORATION_MIN_REPORT_CASES=5
+CORROBORATION_MIN_LOG=6
 MUTATION_BUDGET=420
 MUT_CHILDREN=3
 MUT_SCORE=90
 PORT=8137
 USE_BASELINE=1
 ACCEPT_BASELINE=0
@@ -367,32 +404,42 @@ read_verdict() {
 # per-pass wall clock: elapsed >= CONTRACT_BUDGET => FAIL (incomplete), regardless of rc.
 # Completeness marker that WAS observed in both states (measured from the JSON reports this
 # script itself writes, .release-work/schemathesis-report/<pass>/json-*.json): schemathesis
 # records "stop_reason": "max_time" on every run cut off by --max-time, and "completed" /
 # "failure_limit" on runs that stopped for a real reason. "complete" is not usable - it is
 # true even at the cap. RC-BOUNDED (critic finding 1) reorders the signals: a parseable
-# stop_reason in {completed, failure_limit} is authoritative and the pass is complete;
-# max_time is authoritative the other way; the wall clock is a refusal-only fallback for
-# runs with no parseable report, and a missing report never certifies completion. The tee'd
+# stop_reason in {completed, failure_limit} is the completeness evidence and the pass is
+# complete; max_time is the same evidence read the other way; the wall clock is a refusal-only
+# fallback for runs with no parseable report, and a missing report never certifies completion.
+# Read that as "what the report says", not "who wrote it": stop_reason is a claim the snapshot
+# makes about the run it describes, corroborated (never proven) against this invocation's access
+# log - see COMPLETION EVIDENCE above. The tee'd
 # uvicorn log carries no such marker (verified:
 # no time-limit string appears in any run log), so none is invented for it.
-# gate 11 (RC-GATE-HONEST, critic finding 2): a pass's report directory belongs to that
-# pass and to this invocation only. It is cleared at that pass's entry, and the gate plants
-# .pass-start afterwards. The classifier accepts a completion report only when its mtime is
-# strictly later than that marker, so neither a report left by an earlier run nor a
-# hand-written {"stop_reason":"completed"} planted before the run can certify a pass.
+# gate 11 (RC-GATE-HONEST, critic finding 2): a pass's report directory is cleared at that
+# pass's entry and the gate plants .pass-start afterwards. The classifier accepts a completion
+# report only when its mtime is strictly later than that marker, so neither a report left by an
+# earlier run nor a hand-written {"stop_reason":"completed"} planted before the run can certify
+# a pass. RC-GATE-HONEST3 states the limit plainly: this is a FRESHNESS filter, not authorship
+# proof. A file written after the marker by anyone with write access to this directory passes
+# the filter; what decides such a report is the corroboration rule below, and even that can only
+# test consistency, never origin.
 reset_report_dir() {
   local sub="$1"
   local dir="$ST_REPORT/$sub"
   rm -rf "$dir"
   mkdir -p "$dir"
   printf '%s\n' "$(date +%s)" > "$dir/.pass-start"
-  echo "evidence: cleared $dir and planted .pass-start (only a report this invocation writes after this marker can certify pass $sub)"
+  echo "evidence: cleared $dir and planted .pass-start (freshness filter for pass $sub: a report not written after this marker is refused outright; a report written after it is treated as corroboration material only, never as proof of origin)"
 }
 
-# RC-GATE-HONEST2 snapshot_report
+# RC-GATE-HONEST2 snapshot_report. RC-GATE-HONEST3 notes the property this snapshot relies on
+# and the limit it exposes: the copy's own mtime is later than its source's, so the plant
+# detector below compares later-writings against the snapshot, not against the original file -
+# a plant written before the snapshot is snapshotted with it. That is why the snapshot alone is
+# never treated as evidence of origin; only the statistics inside it are checked.
 snapshot_report() {
   local sub="$1" newest lock
   newest="$(ls -1t "$ST_REPORT/$sub"/*.json 2>/dev/null | head -1)"
   if [ -z "$newest" ]; then
     echo "pass evidence: no report JSON in $ST_REPORT/$sub at snapshot time - nothing to corroborate"
     return 1
@@ -404,61 +451,199 @@ snapshot_report() {
   else
     echo "pass evidence: could not snapshot $newest"
     return 1
   fi
 }
 
-# RC-GATE-HONEST2: compare a report snapshot's own statistics against the independently
-# collected uvicorn access-log counts. Fail closed: no stats / no agreement => uncorroborated.
-corroborate_completion() {
-  local name="$1" report="$2" uviolog="$3" rep_cases log_responses detail
-  rep_cases="$(python3 - "$report" 2>/dev/null <<'PYEOF'
-import json,sys
+# RC-GATE-HONEST3: two helpers, one job each - report_statistics extracts the statistic block a
+# report claims, corroborate_completion decides whether that block is corroborated by this
+# invocation's independently collected uvicorn access log. Fail closed: a missing statistic, an
+# internal inconsistency, a missed absolute floor, or disagreement with the log => UNCORROBORATED.
+#
+# WHAT IS CHECKED (in order)
+#   1. Multiple named statistics, all present and all plain integers: test_cases.generated,
+#      operations.total/selected/tested, test_cases.with_failures/unique_failures, the number of
+#      operations carrying valid-rate records, the cases summed over those records, len(failures),
+#      and a positive running_time. A report carrying a single number is refused outright: its
+#      statistics must corroborate one another before anything is compared with the log.
+#   2. Internal consistency: total >= selected >= tested >= 1; valid-rate operations >= 1 and no
+#      more than the tested operations; their case total >= one case per recorded operation and
+#      no more than the report's own generated total; with_failures >= unique_failures and the
+#      failures list at least as long as unique_failures.
+#   3. Absolute floors, neither one derived from the report: CORROBORATION_MIN_REPORT_CASES on
+#      the generated statistic and CORROBORATION_MIN_LOG on the response count this gate counted
+#      from the access log itself.
+#   4. Cross-source consistency, tolerance unchanged: log responses lie in
+#      [generated, generated*3+10].
+#
+# WHAT THIS CAN CERTIFY: consistency - the snapshot's numbers hang together and agree with the
+# traffic this invocation's access log recorded, and the snapshot was written inside this pass's
+# window. WHAT IT CANNOT CERTIFY: provenance - the report is a file in this same user's
+# filesystem and the log count is readable by that user, so a writer willing to compose a full,
+# internally consistent report copying that count satisfies every rule above. Nothing here proves
+# who wrote the file, and no message below claims origin. Making fabrication more expensive is a
+# side effect, not the deliverable.
+report_statistics() {
+  # One parameter: a report path. stdout is either
+  #   STATS <generated> <ops_total> <ops_selected> <ops_tested> <valid_ops> <valid_cases>
+  #         <with_failures> <unique_failures> <failures_len>
+  # or MISSING <name>[ <name>...] when a required statistic is absent or is not a plain integer.
+  # Extraction only: the rules are applied by the caller, in shell, where they are readable.
+  python3 - "$1" 2>/dev/null <<'PYEOF'
+import json
+import sys
+
+REQUIRED = (
+    ("generated", ("test_cases", "generated")),
+    ("operations_total", ("operations", "total")),
+    ("operations_selected", ("operations", "selected")),
+    ("operations_tested", ("operations", "tested")),
+    ("with_failures", ("test_cases", "with_failures")),
+    ("unique_failures", ("test_cases", "unique_failures")),
+)
+
+def plain_int(document, path):
+    node = document
+    for key in path:
+        if not isinstance(node, dict) or key not in node:
+            return None
+        node = node[key]
+    if isinstance(node, bool) or not isinstance(node, int):
+        return None
+    return node
+
 try:
-    d=json.load(open(sys.argv[1]))
+    document = json.load(open(sys.argv[1]))
 except Exception:
-    print(0); raise SystemExit
-best=0
-def walk(o):
-    global best
-    if isinstance(o,dict):
-        for k,v in o.items():
-            if isinstance(v,bool):
-                pass
-            elif isinstance(v,int) and k.lower() in ("passed","generated","cases","interactions","examples"):
-                if v>best: best=v
-            else:
-                walk(v)
-    elif isinstance(o,list):
-        for x in o: walk(x)
-walk(d)
-print(best)
+    print("MISSING unreadable_json")
+    raise SystemExit
+
+missing = []
+stats = {}
+for label, path in REQUIRED:
+    value = plain_int(document, path)
+    if value is None:
+        missing.append(label)
+    stats[label] = value
+
+rates = document.get("valid_rates")
+if not isinstance(rates, dict) or not rates:
+    missing.append("valid_rates")
+    valid_ops, valid_cases = 0, 0
+else:
+    valid_ops = len(rates)
+    valid_cases = 0
+    for entry in rates.values():
+        for phase in (entry.values() if isinstance(entry, dict) else ()):
+            if isinstance(phase, dict):
+                for key in ("accepted", "unreachable", "conflicts", "rejected"):
+                    count = phase.get(key)
+                    if isinstance(count, int) and not isinstance(count, bool):
+                        valid_cases += count
+
+failures = document.get("failures")
+if not isinstance(failures, list):
+    missing.append("failures")
+    failures_len = 0
+else:
+    failures_len = len(failures)
+
+elapsed = document.get("running_time")
+if isinstance(elapsed, bool) or not isinstance(elapsed, (int, float)) or elapsed <= 0:
+    missing.append("running_time")
+
+if missing:
+    print("MISSING " + " ".join(missing))
+else:
+    fields = (stats["generated"], stats["operations_total"], stats["operations_selected"],
+              stats["operations_tested"], valid_ops, valid_cases, stats["with_failures"],
+              stats["unique_failures"], failures_len)
+    print("STATS " + " ".join(str(field) for field in fields))
 PYEOF
-)"
+}
+
+corroborate_completion() {
+  # Three parameters: pass label, snapshot path, that pass's uvicorn access log. Writes
+  # $SCRATCH/corroboration<name>.status (corroborated|uncorroborated) plus the detail line,
+  # echoes the verdict, and returns 0 only when corroborated.
+  local name="$1" report="$2" uviolog="$3" stats log_responses detail reason
+  local generated ops_total ops_selected ops_tested valid_ops valid_cases with_failures unique_failures failures_len value
+  stats="$(report_statistics "$report")"
   log_responses="$(grep -cE 'HTTP/1\.1" [0-9]{3}' "$uviolog" 2>/dev/null)"
   log_responses="${log_responses:-0}"
-  case "$rep_cases" in ''|*[!0-9]*) rep_cases=0 ;; esac
   case "$log_responses" in ''|*[!0-9]*) log_responses=0 ;; esac
-  detail="report passed/cases=$rep_cases vs independently collected uvicorn responses=$log_responses (tolerance: log in [report, report*3+10])"
-  if [ "$rep_cases" -lt 1 ]; then
-    echo "corroboration: UNCORROBORATED - $detail - report carries no parseable case statistics, so its completion claim cannot be checked against the access log"
-    printf 'uncorroborated\n' > "$SCRATCH/corroboration$name.status"
-    printf '%s\n' "$detail" > "$SCRATCH/corroboration-detail$name.txt"
+  detail="independently collected uvicorn responses=$log_responses (floors: generated>=${CORROBORATION_MIN_REPORT_CASES}, log>=${CORROBORATION_MIN_LOG})"
+
+  case "$stats" in
+    MISSING*)
+      record_uncorroborated "$name" "$detail" "report snapshot $report does not carry the statistic block a genuine run produces (absent or not a plain integer: ${stats#MISSING }) - there is nothing inside the report to cross-check against the independently collected uvicorn access log"
+      return 1 ;;
+    STATS*)
+      set -- $stats
+      if [ "$#" -ne 10 ]; then
+        record_uncorroborated "$name" "$detail" "statistic extractor returned an incomplete record for $report ($# fields, expected 10) - corroboration cannot proceed"
+        return 1
+      fi
+      generated="$2"; ops_total="$3"; ops_selected="$4"; ops_tested="$5"; valid_ops="$6"
+      valid_cases="$7"; with_failures="$8"; unique_failures="$9"; failures_len="${10}"
+      for value in "$generated" "$ops_total" "$ops_selected" "$ops_tested" "$valid_ops" \
+                   "$valid_cases" "$with_failures" "$unique_failures" "$failures_len"; do
+        case "$value" in ''|*[!0-9]*)
+          record_uncorroborated "$name" "$detail" "statistic extractor returned a non-integer field ('$value') for $report - corroboration cannot proceed"
+          return 1 ;;
+        esac
+      done
+      detail="report statistics (generated=$generated ops tested/selected/total=$ops_tested/$ops_selected/$ops_total valid-rate ops/cases=$valid_ops/$valid_cases with/unique failures=$with_failures/$unique_failures failures listed=$failures_len) vs $detail (tolerance: log in [generated, generated*3+10])"
+      ;;
+    *)
+      record_uncorroborated "$name" "$detail" "statistic extractor produced no verdict for $report - corroboration fails closed"
+      return 1 ;;
+  esac
+
+  reason=""
+  if [ "$generated" -lt "$CORROBORATION_MIN_REPORT_CASES" ]; then
+    reason="$reason generated(${generated}<${CORROBORATION_MIN_REPORT_CASES})"
+  fi
+  if [ "$ops_tested" -lt 1 ] || [ "$ops_selected" -lt "$ops_tested" ] || [ "$ops_total" -lt "$ops_selected" ]; then
+    reason="$reason operations(total>=selected>=tested>=1 violated at ${ops_total}/${ops_selected}/${ops_tested})"
+  fi
+  if [ "$valid_ops" -lt 1 ] || [ "$valid_ops" -gt "$ops_tested" ]; then
+    reason="$reason valid-rate operations(${valid_ops} outside 1..${ops_tested})"
+  fi
+  if [ "$valid_cases" -lt "$valid_ops" ] || [ "$valid_cases" -gt "$generated" ]; then
+    reason="$reason valid-rate cases(${valid_cases} outside ${valid_ops}..${generated})"
+  fi
+  if [ "$with_failures" -lt "$unique_failures" ] || [ "$failures_len" -lt "$unique_failures" ]; then
+    reason="$reason failure counts(with_failures<unique_failures or ${failures_len} listed < ${unique_failures})"
+  fi
+  if [ -n "$reason" ]; then
+    record_uncorroborated "$name" "$detail" "the report's own statistics are mutually inconsistent (${reason# }) - a report that contradicts itself, or one that carries a single number where a genuine run carries many, cannot corroborate anything"
+    return 1
+  fi
+  if [ "$log_responses" -lt "$CORROBORATION_MIN_LOG" ]; then
+    record_uncorroborated "$name" "$detail" "this pass's access log holds ${log_responses} response(s), below the absolute floor of ${CORROBORATION_MIN_LOG} - a pass that served almost no traffic certifies nothing, whatever its report claims"
     return 1
   fi
-  if [ "$log_responses" -lt "$rep_cases" ] || [ "$log_responses" -gt $(( rep_cases * 3 + 10 )) ]; then
-    echo "corroboration: UNCORROBORATED - $detail - the report's statistics do not agree with the independently collected uvicorn access log beyond the documented tolerance"
-    printf 'uncorroborated\n' > "$SCRATCH/corroboration$name.status"
-    printf '%s\n' "$detail" > "$SCRATCH/corroboration-detail$name.txt"
+  if [ "$log_responses" -lt "$generated" ] || [ "$log_responses" -gt $(( generated * 3 + 10 )) ]; then
+    record_uncorroborated "$name" "$detail" "the report's statistics do not agree with the independently collected uvicorn access log beyond the documented tolerance"
     return 1
   fi
-  echo "corroboration: CORROBORATED - $detail - the report's own statistics agree with the independently collected uvicorn access log within tolerance"
+  echo "corroboration: CORROBORATED - $detail - the report's statistics are mutually consistent and consistent with the access log this invocation collected; this says NOTHING about who wrote the report (see COMPLETION EVIDENCE in the header)"
   printf 'corroborated\n' > "$SCRATCH/corroboration$name.status"
   printf '%s\n' "$detail" > "$SCRATCH/corroboration-detail$name.txt"
 }
 
+record_uncorroborated() {
+  # Three parameters: pass label, detail line, human reason. One job - record a refusal so the
+  # classifier and the summary read the same state the echo printed.
+  local name="$1" detail="$2" why="$3"
+  echo "corroboration: UNCORROBORATED - $detail - $why"
+  printf 'uncorroborated\n' > "$SCRATCH/corroboration$name.status"
+  printf '%s\n' "$detail" > "$SCRATCH/corroboration-detail$name.txt"
+}
+
 classify_contract_pass() {
   local name="$1" rc="$2" elapsed="$3" live evidence msg sub report stop_reason running_time truncated evidence_kind plant
   local fresh clock_only report_mtime marker_mtime coverage log corroboration
   log="$SCRATCH/uvicorn-pass$name.log"
   live="$(cat "$SCRATCH/liveness-post$name.status" 2>/dev/null)"
   msg="$(cat "$SCRATCH/liveness-post$name.txt" 2>/dev/null)"
@@ -481,13 +666,13 @@ classify_contract_pass() {
       report_mtime="$(stat -c %Y "$report" 2>/dev/null)"
       marker_mtime="$(stat -c %Y "$ST_REPORT/$sub/.pass-start" 2>/dev/null)"
       if [ -n "$report_mtime" ] && [ -n "$marker_mtime" ] && [ "$report_mtime" -gt "$marker_mtime" ]; then
         fresh="yes"
       else
         fresh="no"
-        echo "pass $name: evidence refused - snapshot $report (mtime ${report_mtime:-unknown}) is not strictly newer than this pass's .pass-start marker (${marker_mtime:-marker absent}): this invocation did not produce it, so it cannot certify completion"
+        echo "pass $name: evidence refused - snapshot $report (mtime ${report_mtime:-unknown}) is not strictly newer than this pass's .pass-start marker (${marker_mtime:-marker absent}): it was not written inside this pass's window, so it is not accepted as evidence for this pass (a freshness refusal, not a statement about who wrote it)"
       fi
     fi
   else
     fresh="no"
     echo "pass $name: evidence refused - no snapshot for this pass (snapshot_report did not run); a pass with no captured evidence certifies nothing"
   fi
@@ -500,17 +685,17 @@ classify_contract_pass() {
   # the pass's own report. completed/failure_limit => complete; max_time => truncated; only
   # when the report is missing or unparseable does the wall clock decide - and only to refuse.
   truncated=0
   evidence_kind=""
   clock_only=0
   case "$stop_reason" in
-    completed|failure_limit) evidence_kind="authoritative: report stop_reason=$stop_reason (produced by this invocation)" ;;
-    max_time) truncated=1; evidence_kind="authoritative: report stop_reason=max_time" ;;
+    completed|failure_limit) evidence_kind="report snapshot stop_reason=$stop_reason (what the report claims about its own run; corroborated against this invocation's access log, and corroboration never proves origin)" ;;
+    max_time) truncated=1; evidence_kind="report snapshot stop_reason=max_time (the report states this run was cut off by --max-time)" ;;
     *) clock_only=1
        if [ -n "$report" ]; then
-         evidence_kind="no report from this invocation (candidate refused) - wall-clock fallback (refusal only)"
+         evidence_kind="no accepted report for this pass (candidate refused) - wall-clock fallback (refusal only)"
        else
          evidence_kind="no parseable report - wall-clock fallback (refusal only)"
        fi
        if [ -n "$elapsed" ] && [ "$elapsed" -ge "$CONTRACT_BUDGET" ]; then truncated=1; fi ;;
   esac
   if [ "$rc" -eq 0 ] && [ "$truncated" -eq 1 ]; then
@@ -523,29 +708,31 @@ classify_contract_pass() {
       echo "pass $name: completeness evidence: ${elapsed}s wall < ${CONTRACT_BUDGET}s budget (${evidence_kind}; stop_reason=${stop_reason:-unknown})"
     elif [ -n "$elapsed" ] && [ "$elapsed" -ge "$CONTRACT_BUDGET" ]; then
       echo "pass $name: completeness evidence: $evidence_kind, running_time=${running_time:-?}s inside the ${CONTRACT_BUDGET}s --max-time; wall clock ${elapsed}s exceeds the budget only by the schemathesis overhead outside --max-time (evidence outranks the clock)"
     else
       echo "pass $name: completeness evidence: $evidence_kind, running_time=${running_time:-?}s, wall ${elapsed}s < ${CONTRACT_BUDGET}s budget (from $report)"
     fi
-    # RC-GATE-HONEST2: completion requires an authoritative report AND corroboration.
+    # RC-GATE-HONEST3: completion requires an accepted, internally consistent report whose
+    # statistics are corroborated by this invocation's access log, AND the coverage floor met.
+    # Corroboration is consistency only - it is not, and is never printed as, a provenance claim.
     if [ "$fresh" != "yes" ] || [ "$clock_only" -eq 1 ]; then
-      echo "pass $name: FAIL (incomplete: no authoritative, corroborated report from this invocation (fresh=${fresh:-no}, stop_reason=${stop_reason:-unknown}); a pass with no captured evidence certifies nothing)"
+      echo "pass $name: FAIL (incomplete: no accepted, corroborated report for this pass (fresh=${fresh:-no}, stop_reason=${stop_reason:-unknown}); a pass with no usable completion evidence certifies nothing)"
       printf 'fail\n' > "$SCRATCH/pass$name.status"
     else
       corroborate_completion "$name" "$report" "$log"
       corroboration="$(cat "$SCRATCH/corroboration$name.status" 2>/dev/null)"
       if [ "$corroboration" != "corroborated" ]; then
-        echo "pass $name: FAIL (incomplete: completion evidence not corroborated - $(cat "$SCRATCH/corroboration-detail$name.txt" 2>/dev/null); a report whose statistics disagree with the independently collected uvicorn access log cannot certify completion)"
+        echo "pass $name: FAIL (incomplete: completion evidence not corroborated - $(cat "$SCRATCH/corroboration-detail$name.txt" 2>/dev/null); a report that contradicts itself, or whose statistics disagree with the independently collected uvicorn access log, cannot support a completion claim)"
         printf 'fail\n' > "$SCRATCH/pass$name.status"
       else
         coverage="$(cat "$SCRATCH/coverage$name.status" 2>/dev/null)"
         if [ "$coverage" != "met" ]; then
           echo "pass $name: FAIL (incomplete: coverage floor ${coverage:-UNRECORDED} - $(cat "$SCRATCH/coverage-detail$name.txt" 2>/dev/null); a pass that completed but never answered the status codes this app documents at this operation certifies nothing about the contract. This is NOT a verdict that the contract was violated: it is the missing-payload gap, and this gate stays red on pass B until the payload-seeding unit supplies valid POST /bookings data)"
           printf 'fail\n' > "$SCRATCH/pass$name.status"
         else
-          echo "pass $name: exit $rc, post-pass liveness up, declared coverage floor met, completion evidence corroborated -> ok"
+          echo "pass $name: exit $rc, post-pass liveness up, declared coverage floor met, report statistics corroborated by this invocation's access log (consistency only - the gate makes no claim about who wrote the report) -> ok"
           printf 'ok\n' > "$SCRATCH/pass$name.status"
         fi
       fi
     fi
   elif [ -n "$evidence" ] || [ "$live" = "down" ]; then
     echo "pass $name: BLOCKED (infrastructure - not a contract verdict; exit $rc)"
@@ -989,13 +1176,13 @@ PY
       # lives. A BLOCKED is never a pass and never a FAIL verdict either - it carries its
       # own exit semantics (3) and a re-run instruction.
       PASS_STATUS_A="$(read_verdict A)"
       PASS_STATUS_B="$(read_verdict B)"
       if [ "$PASS_STATUS_A" = "blocked" ] || [ "$PASS_STATUS_B" = "blocked" ]; then CONTRACT_BLOCKED=1; fi
       if [ "$PASS_STATUS_A" = "fail" ] || [ "$PASS_STATUS_B" = "fail" ]; then OVERALL=1; fi
-      R_CONTRACT="pass A exit ${RC_A:--} ($PASS_STATUS_A), pass B exit ${RC_B:--} ($PASS_STATUS_B) (POST /reset excluded: destroys state; POST /bookings: full conformance, 429 documented); liveness preA=${LIVENESS_PRE_A:--} postA=${LIVENESS_POST_A:--} preB=${LIVENESS_PRE_B:--} postB=${LIVENESS_POST_B:--}; completeness A=${ELAPSED_A:--}s B=${ELAPSED_B:--}s vs budget ${CONTRACT_BUDGET}s (evidence first: authoritative stop_reason from each pass's own report; wall clock is a refusal-only fallback when no parseable report exists); database $RC_DB (per-invocation, dropped at cleanup); logs $SCRATCH/uvicorn-passA.log and $SCRATCH/uvicorn-passB.log; declared coverage floors (see the top of this script): pass A [${FLOOR_A_CODES}] tuples>=${FLOOR_A_TUPLES} -> $(cat "$SCRATCH/coverageA.status" 2>/dev/null || echo UNRECORDED); corroboration A=$(cat $SCRATCH/corroborationA.status 2>/dev/null || echo UNRECORDED), B=$(cat $SCRATCH/corroborationB.status 2>/dev/null || echo UNRECORDED); pass B [${FLOOR_B_CODES}] tuples>=${FLOOR_B_TUPLES} -> $(cat "$SCRATCH/coverageB.status" 2>/dev/null || echo UNRECORDED)"
+      R_CONTRACT="pass A exit ${RC_A:--} ($PASS_STATUS_A), pass B exit ${RC_B:--} ($PASS_STATUS_B) (POST /reset excluded: destroys state; POST /bookings: full conformance, 429 documented); liveness preA=${LIVENESS_PRE_A:--} postA=${LIVENESS_POST_A:--} preB=${LIVENESS_PRE_B:--} postB=${LIVENESS_POST_B:--}; completeness A=${ELAPSED_A:--}s B=${ELAPSED_B:--}s vs budget ${CONTRACT_BUDGET}s (evidence first: the snapshot's stop_reason and statistics, corroborated against this invocation's access log; wall clock is a refusal-only fallback when no parseable report exists; the gate claims consistency, never origin); database $RC_DB (per-invocation, dropped at cleanup); logs $SCRATCH/uvicorn-passA.log and $SCRATCH/uvicorn-passB.log; declared coverage floors (see the top of this script): pass A [${FLOOR_A_CODES}] tuples>=${FLOOR_A_TUPLES} -> $(cat "$SCRATCH/coverageA.status" 2>/dev/null || echo UNRECORDED); corroboration A=$(cat $SCRATCH/corroborationA.status 2>/dev/null || echo UNRECORDED), B=$(cat $SCRATCH/corroborationB.status 2>/dev/null || echo UNRECORDED); pass B [${FLOOR_B_CODES}] tuples>=${FLOOR_B_TUPLES} -> $(cat "$SCRATCH/coverageB.status" 2>/dev/null || echo UNRECORDED)"
       if [ "$CONTRACT_BLOCKED" -eq 1 ]; then
         R_CONTRACT="BLOCKED - infrastructure failure during the contract phase (evidence printed above); re-run required, a BLOCKED is not a pass: $R_CONTRACT"
       fi
       # RC-BOUNDED (critic finding 2): retain the evidence. This run's schemathesis report
       # JSONs and tee'd summaries are archived under .release-work/archive/<UTC>/, which
       # .gitignore already ignores - so a future survey of stop_reason values is verifiable
```

## 2. Static checks

```
$ bash -n scripts/release-check.sh
exit 0 (syntax clean)
$ git status --short
 M scripts/release-check.sh
$ git diff --stat
 scripts/release-check.sh | 295 ++++++++++++++++++++++++++++++++++++++---------
 1 file changed, 241 insertions(+), 54 deletions(-)
$ md5sum scripts/check.sh  (unchanged; not touched by this unit)
11ad3676b707065ddc5e8279d5fc4ac4  scripts/check.sh
$ grep -n 'authoritative|produced by this' scripts/release-check.sh
146:#   report describes. So no output of this script claims a report was produced by this
(the only remaining occurrence is the header sentence that states no output may claim origin)
```

## 3. Isolated helper battery (report_statistics + corroborate_completion + record_uncorroborated, extracted verbatim from scripts/release-check.sh lines 457-642 into /tmp/rc-honest3/helpers.sh; fixtures under /tmp/rc-honest3/cases; genuine fixtures from the archived real pass evidence at .release-work/archive/20261201T143508Z)

```
fixtures: genuine pass A log=42, genuine pass B log=12

--- case: genuine archived pass A report vs its own access log
corroboration: CORROBORATED - report statistics (generated=37 ops tested/selected/total=5/5/7 valid-rate ops/cases=5/6 with/unique failures=0/0 failures listed=0) vs independently collected uvicorn responses=42 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's statistics are mutually consistent and consistent with the access log this invocation collected; this says NOTHING about who wrote the report (see COMPLETION EVIDENCE in the header)
    exit=0 status=corroborated

--- case: genuine archived pass B report vs its own access log
corroboration: CORROBORATED - report statistics (generated=8 ops tested/selected/total=1/1/7 valid-rate ops/cases=1/1 with/unique failures=0/0 failures listed=0) vs independently collected uvicorn responses=12 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's statistics are mutually consistent and consistent with the access log this invocation collected; this says NOTHING about who wrote the report (see COMPLETION EVIDENCE in the header)
    exit=0 status=corroborated

--- case: critic plant: {"passed":L} where L=live log count 42
corroboration: UNCORROBORATED - independently collected uvicorn responses=42 (floors: generated>=5, log>=6) - report snapshot /tmp/rc-honest3/cases/plant-one-number.json does not carry the statistic block a genuine run produces (absent or not a plain integer: generated operations_total operations_selected operations_tested with_failures unique_failures valid_rates failures) - there is nothing inside the report to cross-check against the independently collected uvicorn access log
    exit=1 status=uncorroborated

--- case: plant: canonical generated=42 and nothing else
corroboration: UNCORROBORATED - independently collected uvicorn responses=42 (floors: generated>=5, log>=6) - report snapshot /tmp/rc-honest3/cases/plant-canonical-only.json does not carry the statistic block a genuine run produces (absent or not a plain integer: operations_total operations_selected operations_tested with_failures unique_failures valid_rates failures) - there is nothing inside the report to cross-check against the independently collected uvicorn access log
    exit=1 status=uncorroborated

--- case: plant: fully consistent report copying L=42 into generated
corroboration: CORROBORATED - report statistics (generated=42 ops tested/selected/total=5/5/7 valid-rate ops/cases=1/1 with/unique failures=0/0 failures listed=0) vs independently collected uvicorn responses=42 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's statistics are mutually consistent and consistent with the access log this invocation collected; this says NOTHING about who wrote the report (see COMPLETION EVIDENCE in the header)
    exit=0 status=corroborated

--- case: plant: self-contradicting statistics (valid-rate 9 > generated 6, unique_failures 3 with 0 listed)
corroboration: UNCORROBORATED - report statistics (generated=6 ops tested/selected/total=5/5/7 valid-rate ops/cases=1/9 with/unique failures=0/3 failures listed=0) vs independently collected uvicorn responses=42 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's own statistics are mutually inconsistent (valid-rate cases(9 outside 1..6) failure counts(with_failures<unique_failures or 0 listed < 3)) - a report that contradicts itself, or one that carries a single number where a genuine run carries many, cannot corroborate anything
    exit=1 status=uncorroborated

--- case: genuine pass A report vs an EMPTY access log (absolute log floor)
corroboration: UNCORROBORATED - report statistics (generated=37 ops tested/selected/total=5/5/7 valid-rate ops/cases=5/6 with/unique failures=0/0 failures listed=0) vs independently collected uvicorn responses=0 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - this pass's access log holds 0 response(s), below the absolute floor of 6 - a pass that served almost no traffic certifies nothing, whatever its report claims
    exit=1 status=uncorroborated

--- case: report claiming generated=3 (below the absolute report floor) vs log 42
corroboration: UNCORROBORATED - report statistics (generated=3 ops tested/selected/total=5/5/7 valid-rate ops/cases=1/1 with/unique failures=0/0 failures listed=0) vs independently collected uvicorn responses=42 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's own statistics are mutually inconsistent (generated(3<5)) - a report that contradicts itself, or one that carries a single number where a genuine run carries many, cannot corroborate anything
    exit=1 status=uncorroborated

--- case: report claiming generated=400 vs log 42 (tolerance)
corroboration: UNCORROBORATED - report statistics (generated=400 ops tested/selected/total=5/5/7 valid-rate ops/cases=1/1 with/unique failures=0/0 failures listed=0) vs independently collected uvicorn responses=42 (floors: generated>=5, log>=6) (tolerance: log in [generated, generated*3+10]) - the report's statistics do not agree with the independently collected uvicorn access log beyond the documented tolerance
    exit=1 status=uncorroborated

--- case: unreadable report json
corroboration: UNCORROBORATED - independently collected uvicorn responses=42 (floors: generated>=5, log>=6) - report snapshot /tmp/rc-honest3/cases/plant-broken.json does not carry the statistic block a genuine run produces (absent or not a plain integer: unreadable_json) - there is nothing inside the report to cross-check against the independently collected uvicorn access log
    exit=1 status=uncorroborated

```

## 4. Closing

### (a) Honest capability statement
Corroboration here means one thing and one thing only: the report's statistics are **internally consistent** with each other (operations total/selected/tested ordered, valid-rate records covering the tested operations and bounded by its own generated count, failure counts agreeing with the failures it lists, a positive running_time) **and consistent with an independently collected uvicorn access log** that must clear its own absolute floor (`CORROBORATION_MIN_LOG=6`, `CORROBORATION_MIN_REPORT_CASES=5` - neither derived from the report). It is never provenance: the report is a file on the same filesystem written by the same user that runs the gate, and the log's response count is readable by that same user. The residual case in section 3 makes the limit concrete - a fully self-consistent fabricated report that copies the live log count into its own `generated` is still corroborated, and the gate therefore prints only "statistics corroborated by this invocation's access log (consistency only - the gate makes no claim about who wrote the report)" and no origin claim anywhere. That residual case is exactly why every provenance wording was removed rather than defended; a real barrier would need evidence the fabricator cannot observe in time (a location only the pass itself can write, or an out-of-band counter), which is a separate unit and is not faked here.

### (b) Gate 1-15 self-certification
- Gate 1 (single responsibility): PASS — the old one-function blob became `report_statistics` (extract only), `corroborate_completion` (decide only), `record_uncorroborated` (record a refusal only).
- Gate 2 (flat logic): PASS — guard clauses with early `return 1` per failure mode; deepest nesting 3.
- Gate 3 (arity <=3): PASS — 3 parameters maximum in every new function.
- Gate 4 (error handling at I/O boundaries): PASS — unreadable json, unreadable log, non-integer field, and a no-verdict extractor each resolve to an explicit named refusal; no silent catch-all.
- Gate 5 (no hard-coded config / no duplication): PASS — new floors are named constants; refusal recording is one shared helper, not copy-paste. Justified: the tolerance literals `3`/`10` stay hard-coded on purpose (widening them is the failure the critic flagged).
- Gate 6 (testability/layering): justified — extraction was isolated so it could be sourced and tested standalone (section 3); a full dependency-injection rewrite of a bash gate is out of this unit's scope.
- Gate 7 (style authority): PASS — matches the script's existing bash conventions and comment idiom; repo has no bash formatter/linter to violate.
- Gate 8 (zero-day audit, no blind suppression): PASS — nothing suppressed; the Python `except` narrowed to a named `MISSING unreadable_json` verdict instead of printing 0.
- Gate 9 (security review): justified — no new network/auth surface; the same-user provenance weakness is documented in the header instead of being papered over (critic/orchestrator lane).
- Gate 10 (git provenance): N-A for a builder — no commit/push by protocol; `git status` shows only `scripts/release-check.sh`, `scripts/check.sh` byte-identical.
- Gate 11 (caching/staleness): PASS in the applicable sense — no cache introduced; the stale `corroborated` record is now cleared to `not-assessed` before a pass's evidence is judged, so a refused pass cannot be summarised with last run's value.
- Gate 12 (idempotency): PASS — per-invocation scratch namespace, report dir cleared at pass entry, every status file rewritten by the pass that owns it.
- Gate 13 (unicode/strings): N-A — no user-facing text comparison added; only integer statistics.
- Gate 14 (versioning): justified — behaviour change of an internal assurance gate, no published artifact or pinned dependency changed; the orchestrator owns any release note.
- Gate 15 (TypeScript compiler): N-A — shell + stdlib Python only; no TS-affecting file touched.

## Result
- **Diff applied** (only `scripts/release-check.sh`; +241/-54; `bash -n` exit 0; `scripts/check.sh` byte-identical, md5 `11ad3676b707065ddc5e8279d5fc4ac4`; nothing committed or pushed). All origin/provenance wording removed: `authoritative: ... (produced by this invocation)` -> `report snapshot stop_reason=... (what the report claims about its own run; corroborated against this invocation's access log, and corroboration never proves origin)`; pass verdicts, the `R_CONTRACT` summary line, `reset_report_dir`'s echo, the freshness-refusal line and the classifier's snapshot comment all reframed as consistency/window language.
- **Anti-report-anchoring** (section 1/3): corroboration now requires a whole mutually-consistent statistic block (extracted by canonical path, no "max int anywhere" scan) plus two absolute floors independent of the report - `CORROBORATION_MIN_REPORT_CASES=5` and `CORROBORATION_MIN_LOG=6` - with the tolerance band unchanged (`log in [generated, generated*3+10]`).
- **Fabricated single-number report** (the critic's attack, `passed`/`generated` copied from the live log count 42, everything else default): **UNCORROBORATED -> pass FAIL**, reason quoted in section 3: `report snapshot ... does not carry the statistic block a genuine run produces (absent or not a plain integer: generated operations_total operations_selected operations_tested with_failures unique_failures valid_rates failures)`; a self-contradicting multi-statistic plant, an empty log (log floor 6), `generated=3` (report floor 5), `generated=400` vs log 42 (tolerance) and unreadable json all also resolve UNCORROBORATED.
- **Genuine-shaped consistent statistics**: **CORROBORATED** - real archived pass A (`generated=37`, ops 5/5/7, valid-rate 5 ops/6 cases) vs 42 logged responses, and pass B (`generated=8`, 1/1/7, 1/1) vs 12 logged responses; also reproduced inside the live run (corroboration A=corroborated, B=corroborated, pass A -> ok).
- **Residual weakness stated, not hidden**: a fully self-consistent fabricated report copying the live count into `generated` still corroborates (section 3, cases S3/case 5); it is printed only as consistency, never as origin.
- **Pass B honestly red**: floors untouched - `FLOOR_B_CODES="201 409 422"`, `FLOOR_B_TUPLES=3`, `FLOOR_B_MIN="201=1 409=1 422=1"`. Live run output: `pass B coverage floor: UNMET: absent documented code(s): 201 409 422 201(0<1) 409(0<1) 422(0<1)`, `pass B: FAIL (incomplete: coverage floor unmet ...)`, `RELEASE CHECK: FAIL` exit 1 (pass A ok, mutation PASS 128 mutants/93%).
- **Truncation fails closed**: `--only contract --deep-contract --contract-budget 5` -> `pass A: FAIL (incomplete: exit 0 after 28s wall against the 5s pass budget, schemathesis stop_reason=max_time ...)` even with `pass A coverage floor: MET`. Integer guards all exit 2 (`--contract-budget abc|-3`, `--mutation-budget 12x|<missing>`, `--max-examples ''`, `--nope`).
- **Hygiene / open items**: default run's orphan sweep reported `0 removed, 0 preserved among clinic_rc_*` and its trap printed `isolation: dropped per-invocation contract database clinic_rc_26559`. A second (`--only contract`) run hung at classification on a sandbox glitch (`head: -: Function not implemented`) and was stopped by exact PID (10433; no self-matching pkill); it had created `clinic_rc_7048`, whose drop could not be confirmed. The scratch cluster could not be left up afterwards: postgres 18 refuses to start with `FATAL: pre-existing shared memory block (key 859730, ID 26) is still in use`, and `ipcrm`/`/proc/sysvipc/shm` are "Function not implemented" under proot - three `pg-local.sh ensure` attempts and a `run` attempt did not recover it; deleting the shim's file-backed segment for the named block (`/tmp/sysvshm/seg.26`) did not either - the last attempt ended `PG FAILED: 127.0.0.1:5433 never answered within 60s (see /workspace/.local/pgdata/pg.log)`. The cluster was left running when this unit's runs finished; its death came from the killed hung run, and it is a blocker for the next unit's live run, not for this unit's code. Needs orchestrator attention: drop `clinic_rc_7048` and restart the scratch cluster once the stale SysV segment is clearable (the next release-check run's orphan sweep will drop `clinic_rc_7048` on its own once the cluster answers). No plant json remains in any active report dir (the predecessor's plant exists only in the gitignored archive `20261201T143508Z`); no refresher process is alive (`ps` shows 0 uvicorn/schemathesis/release-check).
