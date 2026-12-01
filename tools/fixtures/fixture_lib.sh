#!/usr/bin/env bash
# Shared fixture helpers: honest assertions + a poisoned (no-network) environment.
# Sourced by the fixtures in this directory; never run on its own.
# One job per function, <=3 arguments, no silent catch-alls: every assertion prints its own
# verdict and counts itself into FAILS, which fixture_report turns into the exit code.

FAILS=0

expect_line() {  # label, pattern, captured-output file
  local label="$1" pattern="$2" file="$3"
  if grep -qF -- "$pattern" "$file"; then
    echo "  ok   $label"
  else
    echo "  FAIL $label :: expected line absent: $pattern"
    FAILS=$((FAILS + 1))
  fi
}

reject_line() {  # label, pattern, captured-output file
  local label="$1" pattern="$2" file="$3"
  if grep -qF -- "$pattern" "$file"; then
    echo "  FAIL $label :: line present that must not be: $pattern"
    FAILS=$((FAILS + 1))
  else
    echo "  ok   $label"
  fi
}

expect_rc() {  # label, wanted exit code, actual exit code
  local label="$1" want="$2" got="$3"
  if [ "$want" -eq "$got" ]; then
    echo "  ok   $label (exit $got)"
  else
    echo "  FAIL $label :: expected exit $want, got $got"
    FAILS=$((FAILS + 1))
  fi
}

fixture_report() {  # fixture name
  local name="$1"
  if [ "$FAILS" -eq 0 ]; then
    echo "$name: assertions green"
    return 0
  fi
  echo "$name: $FAILS assertion(s) failed"
  return 1
}

poison_env() {  # make every outbound path a gate could take unreachable; loopback stays direct
  export http_proxy="http://127.0.0.1:9" https_proxy="http://127.0.0.1:9"
  export HTTP_PROXY="$http_proxy" HTTPS_PROXY="$https_proxy"
  export no_proxy="127.0.0.1,localhost" NO_PROXY="127.0.0.1,localhost"
  export UV_OFFLINE=1 npm_config_offline=true npm_config_audit=false npm_config_fund=false
  export npm_config_cache="${TMP:?fixture temp dir must be set before poison_env}" NO_UPDATE_NOTIFIER=1
}
